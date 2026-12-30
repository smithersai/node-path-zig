//! Lexical path operations for Node projects. Choose the input dialect
//! explicitly, independently of the build target or host filesystem.
//! Operations never consult the environment or resolve symbolic links.
const std = @import("std");
const Allocator = std.mem.Allocator;
const Text = []const u8;

/// All fields borrow from the input. A share root can include a separator.
pub const Parts = struct {
    root: Text = "",
    dir: Text = "",
    base: Text = "",
    ext: Text = "",
    name: Text = "",
};

pub const Dialect = enum {
    posix,
    win32,

    pub fn sep(self: Dialect) u8 {
        return if (self == .posix) '/' else '\\';
    }

    fn separator(self: Dialect, c: u8) bool {
        return c == '/' or (self == .win32 and c == '\\');
    }

    fn drive(self: Dialect, s: Text) bool {
        return self == .win32 and s.len >= 2 and std.ascii.isAlphabetic(s[0]) and s[1] == ':';
    }

    pub fn isAbsolute(self: Dialect, s: Text) bool {
        if (self.drive(s)) return s.len > 2 and self.separator(s[2]);
        return s.len > 0 and self.separator(s[0]);
    }

    // A UNC path needs both a host and a nonempty share. The split
    // functions preserve the original separators, normalization folds them.
    const Root = struct {
        end: usize,
        host: Text = "",
        share: Text = "",
    };

    fn prefix(self: Dialect, s: Text) Root {
        if (self.drive(s)) return .{ .end = if (self.isAbsolute(s)) 3 else 2 };
        if (!self.isAbsolute(s)) return .{ .end = 0 };
        const single: Root = .{ .end = 1 };
        if (self == .posix or s.len < 5 or !self.separator(s[1]) or self.separator(s[2])) return single;
        var host_end: usize = 2;
        while (host_end < s.len and !self.separator(s[host_end])) host_end += 1;
        var start = host_end;
        while (start < s.len and self.separator(s[start])) start += 1;
        if (start == s.len) return single;
        var end = start;
        while (end < s.len and !self.separator(s[end])) end += 1;
        return .{
            .end = if (end < s.len) end + 1 else end,
            .host = s[2..host_end],
            .share = s[start..end],
        };
    }

    const Range = struct { start: usize, end: usize };
    fn last(self: Dialect, s: Text, floor: usize) Range {
        var end = s.len;
        while (end > floor and self.separator(s[end - 1])) end -= 1;
        var start = end;
        while (start > floor and !self.separator(s[start - 1])) start -= 1;
        return .{ .start = start, .end = end };
    }

    /// Returns a slice of s or the literal "." when there is no directory.
    pub fn dirname(self: Dialect, s: Text) Text {
        const root = self.prefix(s).end;
        const start = self.last(s, root).start;
        if (start == root) return if (root == 0) "." else s[0..root];
        if (self == .posix and start == 2 and s[0] == '/') return s[0..2];
        return s[0 .. start - 1];
    }

    /// Returns the last component without stripping any optional suffix.
    /// For a UNC share root, basename returns the share while parse().base is empty.
    pub fn basename(self: Dialect, s: Text) Text {
        const range = self.last(s, if (self.drive(s)) 2 else 0);
        return s[range.start..range.end];
    }

    /// Returns the extension including the last dot, or an empty slice.
    pub fn extname(self: Dialect, s: Text) Text {
        return extension(self.basename(s));
    }

    /// Preserves Node's distinctions between parse(), dirname() and extname().
    pub fn parse(self: Dialect, s: Text) Parts {
        const root = self.prefix(s).end;
        const range = self.last(s, root);
        const base = s[range.start..range.end];
        // path.posix.parse("/..") reports a dot in each field, unlike extname.
        const ext = if (self == .posix and root == 1 and range.start == 1 and std.mem.eql(u8, base, ".."))
            base[1..]
        else
            extension(base);
        return .{
            .root = s[0..root],
            .dir = s[0..if (range.start == root) root else range.start - 1],
            .base = base,
            .ext = ext,
            .name = base[0 .. base.len - ext.len],
        };
    }

    /// Format a parsed record. Nonempty dir and base fields take precedence
    /// over root and name/ext. The caller frees the returned buffer.
    pub fn formatAlloc(self: Dialect, allocator: Allocator, parts: Parts) Allocator.Error![]u8 {
        const dir = if (parts.dir.len > 0) parts.dir else parts.root;
        const separator_bytes: Text = if (std.mem.eql(u8, dir, parts.root)) "" else if (self == .posix) "/" else "\\";
        if (parts.base.len > 0) return std.mem.concat(allocator, u8, &.{ dir, separator_bytes, parts.base });
        const dot: Text = if (parts.ext.len > 0 and parts.ext[0] != '.') "." else "";
        return std.mem.concat(allocator, u8, &.{ dir, separator_bytes, parts.name, dot, parts.ext });
    }

    /// Collapse repeated separators, dot segments and cancellable parents.
    /// This is lexical only. It cannot determine whether a file is inside
    /// a directory. The caller frees the returned buffer.
    pub fn normalizeAlloc(self: Dialect, allocator: Allocator, s: Text) Allocator.Error![]u8 {
        const root = self.prefix(s);
        const absolute = self.isAbsolute(s);
        const trailing = s.len > 0 and self.separator(s[s.len - 1]);
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(allocator);
        const device_len = if (self == .win32) reservedPrefix(s) else 0;
        var start = root.end;
        if (root.host.len > 0) {
            try out.appendSlice(allocator, "\\\\");
            if (std.mem.eql(u8, root.host, "?") or std.mem.eql(u8, root.host, ".")) {
                // Device namespaces normally allow ".." to consume the
                // first segment. Named devices instead keep their prefix.
                start = 4;
                const size = reservedPrefix(s[start..]);
                if (size > 0) {
                    try out.appendSlice(allocator, "?\\");
                    try out.appendSlice(allocator, s[start..][0..size]);
                    try out.append(allocator, '\\');
                    start += size;
                } else {
                    try out.appendSlice(allocator, root.host);
                    try out.append(allocator, '\\');
                }
            } else {
                try out.appendSlice(allocator, root.host);
                try out.append(allocator, '\\');
                try out.appendSlice(allocator, root.share);
                try out.append(allocator, '\\');
            }
        } else if (device_len > 0) {
            try out.appendSlice(allocator, ".\\");
            try out.appendSlice(allocator, s[0..device_len]);
            start = device_len;
        } else {
            if (self.drive(s)) try out.appendSlice(allocator, s[0..2]);
            if (absolute) try out.append(allocator, self.sep());
        }

        const floor = out.items.len;
        var protected = floor;
        var segments = std.mem.tokenizeAny(u8, s[start..], if (self == .win32) "\\/" else "/");
        while (segments.next()) |segment| {
            if (std.mem.eql(u8, segment, ".")) continue;
            const parent = std.mem.eql(u8, segment, "..");
            if (parent and out.items.len > protected) {
                // Only scan bytes we are about to discard.
                var end = out.items.len;
                while (end > protected and out.items[end - 1] != self.sep()) end -= 1;
                out.shrinkRetainingCapacity(if (end > protected) end - 1 else end);
                continue;
            }
            if (parent and absolute) continue;
            if (out.items.len > floor) try out.append(allocator, self.sep());
            try out.appendSlice(allocator, segment);
            if (parent) protected = out.items.len;
        }
        if (out.items.len == floor and !absolute) try out.append(allocator, '.');
        if (trailing and out.items.len > floor) try out.append(allocator, self.sep());
        // Do not let a relative path turn into a drive path after "..".
        if (self == .win32 and root.end == 0 and device_len == 0 and s.len > 1 and
            (self.drive(out.items) or colonBoundary(s) or reservedWithoutColon(s)))
        {
            try out.insertSlice(allocator, 0, ".\\");
        }
        return out.toOwnedSlice(allocator);
    }

    /// Ignore empty components, insert a separator between the others,
    /// then apply Node's join rules. A later absolute component does not
    /// reset the path. Windows device names may preserve ".." segments.
    /// The caller frees the returned buffer.
    pub fn joinAlloc(self: Dialect, allocator: Allocator, components: []const Text) Allocator.Error![]u8 {
        var input: std.ArrayList(u8) = .empty;
        defer input.deinit(allocator);
        var allow_unc = false;
        for (components) |part| {
            if (part.len == 0) continue;
            if (input.items.len == 0) {
                allow_unc = part.len > 2 and self.separator(part[0]) and self.separator(part[1]) and !self.separator(part[2]);
            } else {
                try input.append(allocator, self.sep());
            }
            try input.appendSlice(allocator, part);
        }
        var skip: usize = 0;
        if (self == .win32 and !allow_unc) {
            while (skip + 1 < input.items.len and self.separator(input.items[skip]) and self.separator(input.items[skip + 1])) skip += 1;
        }
        // Before converting slashes, Node checks each backslash-delimited
        // component for a reserved device. Such paths keep their dot segments.
        if (skip > 0) input.items[skip] = '\\';
        if (self == .win32 and containsDevice(input.items[skip..])) {
            for (input.items[skip..]) |*c| {
                if (c.* == '/') c.* = '\\';
            }
            return allocator.dupe(u8, input.items[skip..]);
        }
        return self.normalizeAlloc(allocator, input.items[skip..]);
    }
};

fn reservedName(name: Text) bool {
    if (name.len < 3 or name.len > 5) return false;
    const prefix = name[0..3];
    const eq = std.ascii.eqlIgnoreCase;
    if (name.len == 3) return eq(prefix, "con") or eq(prefix, "prn") or eq(prefix, "aux") or eq(prefix, "nul");
    if (!eq(prefix, "com") and !eq(prefix, "lpt")) return false;
    if (name.len == 4) return name[3] >= '1' and name[3] <= '9';
    return name[3] == 0xc2 and (name[4] == 0xb9 or name[4] == 0xb2 or name[4] == 0xb3);
}

fn containsDevice(joined: Text) bool {
    var parts = std.mem.tokenizeScalar(u8, joined, '\\');
    while (parts.next()) |part| {
        if (reservedPrefix(part) > 0) return true;
    }
    return false;
}

fn reservedPrefix(s: Text) usize {
    const i = std.mem.findScalar(u8, s, ':') orelse return 0;
    return if (reservedName(s[0..i])) i + 1 else 0;
}

// Node 24.22.2 compares the substring before the first colon. If there
// isn't one, it drops the last UTF-16 unit. A non-BMP final scalar leaves
// a high surrogate and therefore cannot produce an ASCII device name.
fn reservedWithoutColon(s: Text) bool {
    if (s.len < 4 or s.len > 8 or std.mem.findScalar(u8, s, ':') != null) return false;
    var i = s.len - 1;
    while (i > 0 and s[i] & 0xc0 == 0x80) i -= 1;
    return s.len - i < 4 and reservedName(s[0..i]);
}

fn colonBoundary(s: Text) bool {
    for (s, 0..) |c, i| {
        if (c == ':' and (i + 1 == s.len or s[i + 1] == '/' or s[i + 1] == '\\')) return true;
    }
    return false;
}

fn extension(base: Text) Text {
    const dot = std.mem.findScalarLast(u8, base, '.') orelse return "";
    if (dot == 0 or std.mem.eql(u8, base, "..")) return "";
    return base[dot..];
}

pub const ResolveError = Allocator.Error || error{RelativeWorkingDirectory};

/// Apply POSIX resolve rules from an explicit absolute working directory.
/// The last absolute component resets the path. The caller frees the result.
pub fn resolvePosixAlloc(allocator: Allocator, cwd: Text, parts: []const Text) ResolveError![]u8 {
    if (!posix.isAbsolute(cwd)) return error.RelativeWorkingDirectory;
    var base = cwd;
    var tail = parts;
    for (parts, 0..) |part, i| {
        if (posix.isAbsolute(part)) {
            base = part;
            tail = parts[i + 1 ..];
        }
    }

    var input: std.ArrayList(u8) = .empty;
    defer input.deinit(allocator);
    try input.appendSlice(allocator, base);
    for (tail) |part| {
        if (part.len == 0) continue;
        try input.append(allocator, '/');
        try input.appendSlice(allocator, part);
    }
    // Unlike normalize, resolve never preserves a trailing slash except at root.
    const trimmed = std.mem.trimEnd(u8, input.items, "/");
    return posix.normalizeAlloc(allocator, if (trimmed.len == 0) "/" else trimmed);
}

/// Return the POSIX route from one directory to another. Both arguments
/// resolve from cwd. Equal paths produce an empty string. The caller frees it.
pub fn relativePosixAlloc(allocator: Allocator, cwd: Text, from: Text, to: Text) ResolveError![]u8 {
    const origin = try resolvePosixAlloc(allocator, cwd, &.{from});
    defer allocator.free(origin);
    const target = try resolvePosixAlloc(allocator, cwd, &.{to});
    defer allocator.free(target);

    // Compare components, so that e.g. "/app" and "/apple" only share root.
    var left = std.mem.tokenizeScalar(u8, origin, '/');
    var right = std.mem.tokenizeScalar(u8, target, '/');
    while (left.peek()) |part| {
        if (!std.mem.eql(u8, part, right.peek() orelse break)) break;
        _ = left.next();
        _ = right.next();
    }
    var result: std.ArrayList(u8) = .empty;
    defer result.deinit(allocator);
    while (left.next() != null) {
        if (result.items.len != 0) try result.append(allocator, '/');
        try result.appendSlice(allocator, "..");
    }
    while (right.next()) |part| {
        if (result.items.len != 0) try result.append(allocator, '/');
        try result.appendSlice(allocator, part);
    }
    return result.toOwnedSlice(allocator);
}

pub const posix = Dialect.posix;
pub const win32 = Dialect.win32;

test {
    _ = @import("tests.zig");
}
