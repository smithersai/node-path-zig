const std = @import("std");
const path = @import("node_path");
const Case = struct { dialect: path.Dialect, parts: []const []const u8, record: ?path.Parts = null, cwd: ?[]const u8 = null };

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    var buf: [4096]u8 = undefined;
    var input = std.Io.File.stdin().readerStreaming(init.io, &buf);
    const bytes = try input.interface.allocRemaining(arena, .limited(8 << 20));
    const cases = try std.json.parseFromSliceLeaky([]const Case, arena, bytes, .{});
    var out_buf: [8192]u8 = undefined;
    var output = std.Io.File.stdout().writer(init.io, &out_buf);
    const w = &output.interface;
    try w.writeByte('[');
    for (cases, 0..) |case, i| {
        const p = case.dialect;
        const s = if (case.parts.len == 0) "" else case.parts[0];
        const parts = p.parse(s);
        if (i > 0) try w.writeByte(',');
        if (case.cwd) |cwd| {
            try std.json.Stringify.value(.{
                .resolved = try path.resolvePosixAlloc(arena, cwd, case.parts),
                .relative = try path.relativePosixAlloc(arena, cwd, s, if (case.parts.len < 2) "" else case.parts[1]),
            }, .{}, w);
            continue;
        }
        try std.json.Stringify.value(.{
            .absolute = p.isAbsolute(s),
            .dirname = p.dirname(s),
            .basename = p.basename(s),
            .extname = p.extname(s),
            .parse = parts,
            .format = try p.formatAlloc(arena, case.record orelse parts),
            .normalized = try p.normalizeAlloc(arena, s),
            .joined = try p.joinAlloc(arena, case.parts),
        }, .{}, w);
    }
    try w.writeByte(']');
    try w.flush();
}
