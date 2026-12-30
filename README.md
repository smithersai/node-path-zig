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
`Parts`. Each dialect method ending in `Alloc` returns a new byte slice or
`error.OutOfMemory`. Free the result with the same allocator.

## Resolve a POSIX path from a known directory

Use the top-level functions for builds that supply their own working
directory. The directory must start with `/`. Both calls return
`error.RelativeWorkingDirectory` for an empty or relative directory,
even if the next path is absolute. Neither reads the process directory.

| Function | Behavior |
| --- | --- |
| `resolvePosixAlloc(allocator, cwd, parts)` | Resolve the parts from left to right. A later absolute part replaces everything before it. Drop trailing slashes except at root. |
| `relativePosixAlloc(allocator, cwd, from, to)` | Resolve both paths from the same directory and compare entire path components. Equal paths give an empty slice. |

Run this test from the checkout. It starts in `/work/app` and selects
a different build directory. Using `posix.joinAlloc` here would keep
the earlier components.

```sh
sample=$(mktemp -d)
cat > "$sample/route.zig" <<'ZIG'
const std = @import("std");
const path = @import("node_path");

test "route to a build artifact" {
    const a = std.testing.allocator;
    const cwd = "/work/app";
    const dest = try path.resolvePosixAlloc(a, cwd, &.{ "src", "/out", "app.js/" });
    defer a.free(dest);
    try std.testing.expectEqualStrings("/out/app.js", dest);
    const route = try path.relativePosixAlloc(a, cwd, ".", dest);
    defer a.free(route);
    try std.testing.expectEqualStrings("../../out/app.js", route);
    try std.testing.expectError(error.RelativeWorkingDirectory, path.resolvePosixAlloc(a, ".", &.{}));
}
ZIG
zig test --dep node_path -Mroot="$sample/route.zig" -Mnode_path=src/root.zig
rm "$sample/route.zig"
rmdir "$sample"
```

Expect one passing test. Each result belongs to the caller, including
the empty result. Use the same allocator to release it.

## Upgrade from 0.1.0

Use a fresh clone with no local edits. The following commands expect
the checkout root as the working directory. They store an input file
outside the repository and use the same consumer with both versions.
The library itself stores no state.

```sh
old=a02ce9a0a51dfc0e0b524fe789bb86c73ceba554
new=$(git rev-parse main)
git switch --detach "$old"
state=$(mktemp -d)
printf 'src/../assets/icon.svg' > "$state/file.txt"
cat > "$state/consumer.zig" <<'ZIG'
const std = @import("std");
const path = @import("node_path");

test "read an existing project path" {
    const a = std.testing.allocator;
    const file = try path.posix.normalizeAlloc(a, @embedFile("file.txt"));
    defer a.free(file);
    try std.testing.expectEqualStrings("assets/icon.svg", file);
}
ZIG
check_saved_path() {
  zig test --dep node_path -Mroot="$state/consumer.zig" -Mnode_path=src/root.zig
}
check_saved_path
git switch main
test "$(git rev-parse HEAD)" = "$new"
check_saved_path
zig build example
```

Expect one passing test on each version and the two original example
lines. Run the new [route example](#resolve-a-posix-path-from-a-known-directory)
and [compatibility checks](#check-compatibility) on main. If a downstream
build fails, restore the previous dependency revision and package hash
together. To rehearse rollback and return to the new version in this clone,
use the same shell.

```sh
git switch --detach "$old"
check_saved_path
git switch main
check_saved_path
printf 'src/../assets/icon.svg' | cmp - "$state/file.txt"
rm "$state/file.txt" "$state/consumer.zig"
rmdir "$state"
```

Both tests should pass again. The byte comparison should be silent.
See the [changelog](CHANGELOG.md) for API additions.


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
  strings with unpaired surrogates, Windows path resolution,
  reading the process working directory and filesystem access. Check those calls separately before a migration.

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
generator. The first pass checks 24,110 cases with eight operations each,
including formatting caller-supplied records as well as parsed ones.
The second checks POSIX resolution and relative paths on 12,055 input
lists. Expect both counts. On a difference the test prints the operation, input, Zig result and Node
result. Add a focused [native regression](src/tests.zig) before changing
the implementation.

## Clean up

In this disposable checkout, remove `.zig-cache` and `zig-out` to clear
local build outputs. Delete the separate `asset.zig` example you created
in the parent directory. Run `git status --short` in the checkout and
expect no output. The library installs no services.

[MIT license](LICENSE)
