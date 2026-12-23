# Task P2B: Effect Boundary, Atomic File I/O & In-Memory Mocks

## Objective
Implement `src/effects/` to define Blood effect interfaces for all host interactions (file system, clock, standard I/O), provide real Windows-compatible atomic file providers with revision checking, and supply deterministic in-memory mock providers for headless tests.

## Allowed Files
- `src/effects/**`
- `tests/effects_test.*`
- `HANDOFF_LOG.md`

## Requirements
1. **Explicit Blood Effect Declarations:**
   - Define clean effect interfaces for:
     - **FileSystem:** read UTF-8 file, atomic write UTF-8 file, stat/revision metadata, existence check.
     - **Clock:** deterministic timestamp/monotonic read (only where needed for logs/metadata).
     - **Stdio:** write `stdout`, write `stderr`, read `stdin`, process exit code reporting.
2. **Atomic Writes (Crash-Safe):**
   - Writes MUST write to a temporary file in the same directory, flush, and atomically rename/replace the target file so a save never leaves a partially written `.hemo` file as the only copy.
3. **Document Revision Tracking & External-Change Conflict Detection:**
   - Define a `FileRevision` token (e.g., content hash + size/mtime metadata) returned on load and save.
   - `write_if_unchanged(path, content, expected_rev)` MUST verify the on-disk file still matches `expected_rev` before overwriting; if changed externally, fail with a structured revision-conflict `Diagnostic` (exit code `3` in CLI) rather than silently overwriting.
   - Provide an explicit forced-write path (`write_force(path, content)`) for `:w!` / `--force`.
   - Provide `has_external_change(path, expected_rev) -> Result<bool, Diagnostic>` for UI and CLI reload/conflict checks.
4. **Deterministic In-Memory Providers (Test Harness):**
   - Implement an in-memory `MockFs` supporting simulated external modifications, read/write failures, atomic writes, and revision checks without touching the real disk.
   - Implement `MockClock` and `MockStdio` (capturing `stdout`/`stderr` buffers cleanly for CLI tests).

## Acceptance Criteria
- Tests using `MockFs` verify atomic write semantics, clean revision match on save, conflict detection when a file changes externally between load and save, forced overwrite behavior, and `MockStdio` stream capture.
- Smoke tests for the real FS provider (using a dedicated temporary test directory and cleaning up afterward) verify atomic write + revision check on Windows.
- Zero dependencies on `src/ui/` or `src/cli/`; only `src/model/` (for `Diagnostic`) as needed.
- Build and test suite pass with 0 warnings/failures.
- Append handoff entry to `HANDOFF_LOG.md`.
