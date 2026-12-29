const std = @import("std");
const path = @import("node_path");

pub fn main() !void {
    const allocator = std.heap.page_allocator;
    const cache = try path.posix.joinAlloc(allocator, &.{ "/work", "tmp/..", "artifacts" });
    defer allocator.free(cache);
    const parent = path.win32.dirname("\\\\wsl.localhost\\Ubuntu\\home\\project\\README.md");
    std.debug.print("{s}\n{s}\n", .{ cache, parent });
}
