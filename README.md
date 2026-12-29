# node-path-zig

Work with paths from a Node project on any build host. For example, a
Linux process can locate the parent of a Windows file without opening it.
Choose the path dialect at each call. The library needs only Zig 0.17.1.

## Try both dialects

Use Git and Zig 0.17.1 on Linux x86-64 in an empty directory. Only the
clone needs network access. No credentials or package installation are
required. Run these commands in the same shell.

```sh
git clone https://github.com/smithersai/node-path-zig.git
cd node-path-zig
zig build example
zig build test --summary all
```

The [example](examples/demo.zig) joins a cache directory and finds the
parent of a WSL file. Expect these two lines on standard error, followed
by a passing test summary.

```text
/work/artifacts
\\wsl.localhost\Ubuntu\home\project
```

## Import it from a separate program

In the parent directory of the checkout, save this as `asset.zig`.

```zig
const std = @import("std");
const path = @import("node_path");

pub fn main() !void {
    const allocator = std.heap.page_allocator;
    const parts = path.posix.parse("images/logo.dark.svg");
    const asset = try path.win32.joinAlloc(allocator, &.{ "D:\\build", parts.base });
    defer allocator.free(asset);
    std.debug.print("{s} {s}\n", .{ parts.ext, asset });
}
```

Run this command from the directory containing `asset.zig`.

```sh
zig run --dep node_path -Mroot=asset.zig -Mnode_path=node-path-zig/src/root.zig
```

Expected standard error

```text
.svg D:\build\logo.dark.svg
```

If Zig cannot find the module, check that `node-path-zig/src/root.zig`
exists relative to the directory where you ran the command.

For a build dependency, pin a reviewed checkout alongside your project.
In your application's `build.zig.zon`, put the following field inside
`.dependencies`.

```zig
.node_path = .{ .path = "../node-path-zig" },
```

In `build.zig`, attach the module after creating your executable.

```zig
const dep = b.dependency("node_path", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("node_path", dep.module("node_path"));
```

## API and ownership

Use `posix` for slash-separated paths and `win32` for Windows paths. Both
are values of `Dialect`. Inputs represent well-formed UTF-8 text. The
library processes them lexically and leaves their encoding unchecked.

| Method | Result |
| --- | --- |
| `sep()` | One separator byte for output |
| `isAbsolute(s)` | Whether the input is rooted under this dialect |
| `dirname(s)` | Parent directory or a literal dot |
| `basename(s)` | Last component after removing trailing separators |
| `extname(s)` | Last extension, including its dot when present |
| `parse(s)` | A `Parts` record with `root`, `dir`, `base`, `name` and `ext` |
| `formatAlloc(allocator, parts)` | Build a path, preferring nonempty `dir` and `base` over `root` and `name` plus `ext` |
| `normalizeAlloc(allocator, s)` | Resolve lexical dot segments, collapse separators and retain a trailing separator when appropriate |
| `joinAlloc(allocator, segments)` | Skip empty arguments, insert separators and apply Node's join rules |

Keep the input alive for all borrowed slices, including those in
`Parts`. Each method ending in `Alloc` returns a new byte slice or
`error.OutOfMemory`. Free the result with the same allocator.

## Compatibility limits

The reference is [Node 24.22.2](https://nodejs.org/download/release/v24.22.2/docs/api/path.html).
Verify other versions before switching callers.

- For `//host/share`, Windows `basename` returns `share` and `parse` puts
  the entire path in `root`, leaving `base` empty.
- A drive-relative path such as `D:work` stays drive-relative.
  Windows device names have special rules. For example, joining
  `a\COM1:`, `..` and `x` retains the parent segment when the first
  argument contains a backslash. Forward slashes can change the result.
- On POSIX, `dirname("//a")` returns `//` and `parse("//a").dir` returns `/`.
  Splitting and formatting can lose trailing separators.
- This package omits suffix stripping, glob matching, file URLs, UTF-16
  strings with unpaired surrogates, process-relative resolution and
  filesystem access. Check those calls separately before a migration.

Lexical operations cannot establish filesystem containment. They do
not resolve links, check permissions or validate filenames. Never use
the resulting string alone to authorize a file operation.

## Check compatibility

With Node 24.22.2 on your path, run these in the checkout. The parity
step invokes Node's built-in `path` module directly. No npm install is
needed.

```sh
zig fmt --check build.zig build.zig.zon src examples tests
zig build test -Doptimize=ReleaseSafe --summary all
zig build parity
```

The [comparison](tests/parity.mjs) uses fixed edge cases and a seeded
generator. Each input checks eight operations for one dialect, including formatting
caller-supplied records as well as parsed ones. On a
difference the test prints the operation, input, Zig result and Node
result. Add a focused [native regression](src/tests.zig) before changing
the implementation.

[MIT license](LICENSE)
