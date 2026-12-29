const std = @import("std");
const t = std.testing;
const path = @import("root.zig");
const p = path.posix;
const w = path.win32;
const Text = []const u8;

fn expectOwned(expected: Text, actual: std.mem.Allocator.Error![]u8) !void {
    const s = try actual;
    defer t.allocator.free(s);
    try t.expectEqualStrings(expected, s);
}

test "the input dialect is independent of the build target" {
    try t.expect(p.isAbsolute("/"));
    try t.expect(!p.isAbsolute("D:/x"));
    try t.expect(w.isAbsolute("D:/x"));
    try t.expect(w.isAbsolute("\\leaf"));
    try t.expect(!w.isAbsolute("D:work"));
    try t.expect(!w.isAbsolute(""));
    try t.expect(!w.isAbsolute("1:/"));
    try t.expect(!w.isAbsolute("é:/"));
    try t.expectEqualStrings(".", p.dirname("a\\b"));
    try t.expectEqualStrings("a", w.dirname("a\\b"));
}

test "empty inputs, roots and trailing separators" {
    for ([_]path.Dialect{ p, w }) |dialect| {
        try t.expectEqualStrings(".", dialect.dirname(""));
        try t.expectEqualStrings("", dialect.parse("").dir);
        try t.expectEqualStrings("", dialect.basename("/"));
        try t.expectEqualStrings("", dialect.extname("/"));
        try t.expectEqualStrings("/", dialect.dirname("///"));
        try t.expectEqualStrings("a/", dialect.dirname("a//b//"));
        try t.expectEqualStrings("b", dialect.basename("a//b//"));
        try expectOwned(".", dialect.joinAlloc(t.allocator, &.{}));
        try expectOwned(".", dialect.joinAlloc(t.allocator, &.{ "", "" }));
        try expectOwned(".", dialect.normalizeAlloc(t.allocator, ""));
    }
}

test "POSIX split methods intentionally disagree for two leading slashes and parent" {
    try t.expectEqualStrings("//", p.dirname("//leaf"));
    try t.expectEqualStrings("/", p.parse("//leaf").dir);
    try t.expectEqualStrings(".", p.parse("/../").ext);
    try t.expectEqualStrings("", p.extname("/../"));
    try t.expectEqualStrings("", p.parse("//..").ext);
    try t.expectEqualStrings("", w.parse("/..").ext);
}

test "dotfiles, multibyte names and literal zero bytes" {
    for ([_]path.Dialect{ p, w }) |dialect| {
        const parts = dialect.parse("folder/.env.景///");
        try t.expectEqualStrings("folder", parts.dir);
        try t.expectEqualStrings(".env.景", parts.base);
        try t.expectEqualStrings(".env", parts.name);
        try t.expectEqualStrings(".景", parts.ext);
        try t.expectEqualStrings("", dialect.extname(".env"));
        try t.expectEqualStrings(".", dialect.extname("..."));
        try t.expectEqualStrings(".zig", dialect.extname("a\x00b.zig"));
        try t.expectEqualStrings("", dialect.extname(".."));
    }
}

test "drive relative names never inherit the host working directory" {
    try t.expectEqualStrings("d:", w.dirname("d:foo"));
    try t.expectEqualStrings("", w.basename("d:"));
    try t.expectEqualStrings("foo", w.basename("d:foo"));
    try t.expectEqualStrings("d:/", w.parse("d:/foo").root);
    try expectOwned("d:.", w.normalizeAlloc(t.allocator, "d:"));
    try expectOwned("d:..\\dir", w.normalizeAlloc(t.allocator, "d:folder/../../dir"));
    try expectOwned("d:\\dir", w.normalizeAlloc(t.allocator, "d:/folder/../../dir"));
}

test "UNC share is part of the root and can still be a basename" {
    const root = "//host//share";
    const parsed = w.parse(root);
    try t.expectEqualStrings(root, parsed.root);
    try t.expectEqualStrings(root, parsed.dir);
    try t.expectEqualStrings("", parsed.base);
    try t.expectEqualStrings("share", w.basename(root));
    try t.expectEqualStrings("//host/share/", w.dirname("//host/share/file"));
    try t.expectEqualStrings("\\\\wsl.localhost\\Ubuntu\\home", w.dirname("\\\\wsl.localhost\\Ubuntu\\home\\project"));
    try expectOwned("\\\\host\\share\\", w.normalizeAlloc(t.allocator, root));
    try expectOwned("\\\\host\\share\\leaf", w.normalizeAlloc(t.allocator, "//host/share/a/../../../leaf"));
    try expectOwned("\\host\\", w.normalizeAlloc(t.allocator, "//host//"));
}

test "format prefers nonempty dir and base, inserts a missing period" {
    try expectOwned("d:leaf", w.formatAlloc(t.allocator, .{ .root = "d:", .base = "leaf" }));
    try expectOwned("/leaf", p.formatAlloc(t.allocator, .{ .root = "/", .name = "leaf" }));
    try expectOwned("dir/name.md", p.formatAlloc(t.allocator, .{ .root = "/", .dir = "dir", .name = "name", .ext = "md" }));
    try expectOwned("dir\\a", w.formatAlloc(t.allocator, .{ .dir = "dir", .name = "b", .ext = ".md", .base = "a" }));
    try expectOwned(".foo", p.formatAlloc(t.allocator, .{ .ext = ".foo" }));
    try expectOwned("", p.formatAlloc(t.allocator, .{}));
}

test "normalize above root, repeated parents and trailing slashes" {
    try expectOwned("../../c", p.normalizeAlloc(t.allocator, "../a/b/../../../c"));
    try expectOwned("/", p.normalizeAlloc(t.allocator, "/a/../..//"));
    try expectOwned("./", p.normalizeAlloc(t.allocator, "a/../"));
    try expectOwned("..\\..\\", w.normalizeAlloc(t.allocator, "..\\ignore/../../"));
    try expectOwned("/var/artifacts", p.joinAlloc(t.allocator, &.{ "/var", "ignored/..", "/artifacts" }));
    try expectOwned("/var/dir/", p.joinAlloc(t.allocator, &.{ "", "/var", "", "dir/", "" }));
}

test "join only forms a UNC root with a host in the first argument" {
    try expectOwned("\\host\\share", w.joinAlloc(t.allocator, &.{ "//", "host", "share" }));
    try expectOwned("\\\\host\\share\\", w.joinAlloc(t.allocator, &.{ "", "//host", "share" }));
    try expectOwned("\\host\\share", w.joinAlloc(t.allocator, &.{ "///host", "share" }));
    try expectOwned("\\a\\b", w.joinAlloc(t.allocator, &.{ "/", "/a", "//b" }));
}

test "relative colons and reserved device names follow Node 24" {
    try expectOwned(":", w.normalizeAlloc(t.allocator, ":"));
    try expectOwned(".\\D:x", w.normalizeAlloc(t.allocator, "a/../D:x"));
    try expectOwned(".\\prefix:\\path", w.normalizeAlloc(t.allocator, "prefix:/path"));
    try expectOwned(".\\COM1:.", w.normalizeAlloc(t.allocator, "COM1:"));
    try expectOwned(".\\COM1é", w.normalizeAlloc(t.allocator, "COM1é"));
    try expectOwned("COM1🐈", w.normalizeAlloc(t.allocator, "COM1🐈"));
    try expectOwned(".\\aUx:x", w.normalizeAlloc(t.allocator, "aUx:x"));
    try expectOwned(".\\LPT³:foo", w.normalizeAlloc(t.allocator, "LPT³:foo"));
    try expectOwned("COM0:foo", w.normalizeAlloc(t.allocator, "COM0:foo"));
    try expectOwned("\\\\?\\NUL:\\x", w.normalizeAlloc(t.allocator, "//./NUL:x"));
    try expectOwned("\\\\?\\", w.normalizeAlloc(t.allocator, "//?/C:/.."));
    try expectOwned("a\\COM1:\\..\\x", w.joinAlloc(t.allocator, &.{ "a\\COM1:", "..", "x" }));
    try expectOwned(".\\a\\x", w.joinAlloc(t.allocator, &.{ "a/COM1:", "..", "x" }));
}

fn exercise(a: std.mem.Allocator) !void {
    const leaf = try w.joinAlloc(a, &.{ "a", "..", "L:document", "end" });
    defer a.free(leaf);
    const rendered = try w.formatAlloc(a, w.parse(leaf));
    defer a.free(rendered);
    try t.expectEqualStrings(leaf, rendered);
    const device = try w.joinAlloc(a, &.{ "dir", "PRN:", "x" });
    defer a.free(device);
}

test "allocation failure frees all intermediate buffers" {
    try t.checkAllAllocationFailures(t.allocator, exercise, .{});
}
