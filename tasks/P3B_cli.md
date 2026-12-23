# Task P3B: Headless `hemo` CLI & Versioned JSON Interface

## Objective
Implement `src/cli/` to expose the `hemo` headless executable over `src/commands/`, `src/engine/`, `src/codec/`, and `src/effects/`, strictly adhering to `docs/CONTRACTS.md` Section 4 and `docs/PRODUCT_GUIDE.md` Section 6.2.

## Allowed Files
- `src/cli/**`
- `tests/cli_test.*`
- `HANDOFF_LOG.md`

## Requirements
1. **Output & Exit Code Contract (`docs/CONTRACTS.md` Section 4):**
   - Write machine-readable JSON envelopes (`schema_version: 1`, `command`, `ok`, `data`) to `stdout` via `Stdio` effect.
   - Write structured JSON diagnostics (`schema_version: 1`, `ok: false`, `diagnostics: [...]`) to `stderr` via `Stdio` effect.
   - Return exact exit codes:
     - `0` = success
     - `1` = validation, formula, or command error
     - `2` = CLI argument / usage error
     - `3` = I/O or external revision conflict error
   - Never prompt interactively; all behavior MUST be determined by CLI arguments.
2. **MVP Subcommands:**
   - `hemo check <file>`: parse `.hemo`, parse all formulas, build deps, recalculate, report syntax/ref/cycle diagnostics.
   - `hemo read <file> [--range A1:D20]`: return workbook summary or bounded range with each populated cell's input, computed value, display string, style, and error.
   - `hemo inspect <file> <A1>`: return cell input, value, display string, precedents, and dependents.
   - `hemo explain <file> <A1>`: return evaluation trace and error origin.
   - `hemo mutate <file> --cmd "..." [--cmd "..."] [--force]`: atomic read-modify-write executing one or more semantic commands via `src/commands/`, checking file revision before atomic save (unless `--force`).
   - `hemo format <file>`: validate and canonically rewrite `<file>` atomically.
   - `hemo import <csv> <file>`: import RFC-4180 CSV into a new/overwritten `.hemo 1` file (atomic write).
   - `hemo export <file> <csv>`: evaluate `<file>` and export display values as RFC-4180 CSV.
3. **Zero Duplicate Business Logic:**
   - All command execution, validation, formatting, and file I/O MUST go through `src/commands/`, `src/engine/`, `src/codec/`, and `src/effects/`.

## Acceptance Criteria
- Headless tests (using `MockFs` and `MockStdio`) verify every subcommand, JSON schema envelope shape, `stdout`/`stderr` separation, all four exit codes (`0`, `1`, `2`, `3`), bounded `--range` reads, atomic multi-command `mutate`, and revision-conflict handling (`--force` vs. default).
- Build and test suite pass with 0 warnings/failures.
- Append handoff entry to `HANDOFF_LOG.md`.
