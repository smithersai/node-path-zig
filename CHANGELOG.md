# Changes

## 0.2.0

- Added `resolvePosixAlloc` and `relativePosixAlloc`. Supply an absolute
  working directory on every call. The functions never read process state.
- Existing exports and example output are unchanged. See the
  [upgrade walkthrough](README.md#upgrade-from-010) to check a saved path.

## 0.1.0

Initial POSIX and Windows dialects for parsing, formatting, joining,
normalizing and inspecting paths.
