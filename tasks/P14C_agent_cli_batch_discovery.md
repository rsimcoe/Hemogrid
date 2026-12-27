# Task P14C: Agent Batching (`--stdin`/`--script`), `hemo capabilities` & `hemo read --compact`

## Objective
Remove the three biggest practical friction points for AI agents operating `hemo`:
1. **Batch mutations without OS argv limits:** Add `--stdin` and `--script <path>` to `hemo mutate` so an agent can pipe or supply hundreds of semantic commands in a single atomic, revision-checked transaction.
2. **Self-describing capability discovery:** Add `hemo capabilities` returning a machine-readable JSON manifest of supported formula functions (names + arity), semantic commands (names + usage + mutate-allowed flag), format tokens, schema versions, and engine limits—so agents never hallucinate unsupported functions or commands.
3. **Token-efficient reads:** Add `--compact` to `hemo read` so agents inspecting large ranges don't burn context tokens on repeated default `style` objects and null `error` fields.

## Prerequisites
- Tasks `P14A` and `P14B` completed and verified (`blood.exe check`, `lint`, `test` all pass).

## Allowed Files
- `src/cli/main.blood`
- `src/commands/commands.blood` (only if helper exports are needed for capabilities/command metadata)
- `docs/CONTRACTS.md` (§4 Headless `hemo` CLI Contract)
- `README.md` (document `--stdin`, `--script`, `capabilities`, and `read --compact`)
- `tests/cli_test.blood`
- `tests/e2e/parity_test.blood`
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/eval/`, `src/codec/`, `src/engine/`, `src/effects/`, or `src/ui/`.

## Requirements

### 1. `hemo mutate` Batch Input (`--stdin` and `--script <path>`) (`src/cli/main.blood`)
- Extend `hemo mutate <file>` option parsing:
  - Keep `--cmd "<command>"` (repeatable) and `--force` working identically.
  - Add `--stdin`: reads newline-delimited commands from `effects.read_stdin()` (already implemented in `src/effects/stdio.blood` with `MockStdio` support!).
  - Add `--script <path>`: reads newline-delimited commands from `effects.read_text(path)`.
  - Line parsing rules for `--stdin` and `--script`:
    - Split on `\n` (strip trailing `\r`).
    - Trim leading/trailing whitespace; ignore blank lines and comment lines starting with `#`.
    - Each remaining line is appended as a semantic command string in order.
  - Validation rules (exit 2 `E_CLI_USAGE`):
    - `--stdin` and `--script` are mutually exclusive (cannot combine both; reject duplicate `--stdin` or duplicate `--script`).
    - Combining `--cmd` with `--stdin` or `--script` is allowed (or cleanly disallowed — pick **disallowed with a clear `E_CLI_USAGE` message** so execution order is never ambiguous, and document it in `CONTRACTS.md`!).
    - If the resulting command list is empty (e.g. blank script/stdin), fail with `E_CLI_USAGE` (exit 2) without touching the file.
  - Execution semantics:
    - Identical atomic transaction behavior to `--cmd`: if ANY command fails validation or is disallowed in `mutate` (`E_COMMAND_REJECTED`), abort the entire batch and leave `<file>` untouched on disk!
    - Single atomic revision-checked write at the end (`--force` overrides revision conflict as before).
  - Note on capability rows: `execute_invocation` will now need `effects.Stdio` when reading `--stdin` (or read stdin inside `run_cli` / pass `needs { effects.FileSystem, effects.Stdio }`). Keep `run_cli` signature (`needs { effects.FileSystem, effects.Clock, effects.Stdio }`) unchanged so all existing tests compile cleanly!

### 2. `hemo capabilities` Subcommand (`src/cli/main.blood`)
- No file argument required (`hemo capabilities`; any extra args fail with `E_CLI_USAGE` exit 2).
- Pure (no file I/O required); derives everything from the single semantic core (`eval.function_specs()`, `commands.command_specs()`, `cli.SCHEMA_VERSION`, `formula.MAX_AST_DEPTH`, `commands.MAX_RANGE_CELLS`):
  - JSON `data` shape:
    ```json
    {
      "cli_schema_version": 1,
      "hemo_format_version": 1,
      "limits": {
        "max_ast_depth": 64,
        "max_range_cells": 100000,
        "max_col": "XFD",
        "max_row": 1048576
      },
      "functions": [
        { "name": "SUM", "min_args": 1, "max_args": null },
        ...
      ],
      "commands": [
        { "name": "set", "usage": "...", "help": "...", "mutate_allowed": true },
        ...
      ],
      "format_tokens": [
        "general", "number", "number:<0-255>", "currency", "percent",
        "bold", "align:left", "align:center", "align:right", "fill:#RRGGBB"
      ]
    }
    ```
  - Never hardcode the function list in `src/cli/`—read it directly from `eval.function_specs()` so it automatically stays in sync when Phase 15 adds financial functions!

### 3. `hemo read --compact` Flag (`src/cli/main.blood`)
- Add optional `--compact` flag to `hemo read <file> [--range A1:D20] [--sheet <name|index>] [--compact]`.
  - Reject duplicate `--compact` with `E_CLI_USAGE` (exit 2).
- When `--compact` is omitted: output is byte-for-byte identical to today.
- When `--compact` is passed with `--range`:
  - Each cell object emits a compact, token-efficient representation:
    - Always include `"addr"`, `"display"`, and `"value"` (compact primitive: JSON number/string/bool/null or `{"error":"#DIV/0!"}` — or keep `"value"` as raw scalar/error string; keep it clean and documented in `CONTRACTS.md`!).
    - Include `"formula": "=..."` ONLY when `input` is a formula (omit raw `"input"` for literals since `"value"` already carries it!).
    - Include `"error": "#..."` ONLY when the cell has an error (omit `"error": null`).
    - Include `"style"` ONLY when the cell's style differs from `model.Style.default()` (omit default unstyled objects!).
- When `--compact` is passed without `--range` (summary mode): returns the existing summary payload cleanly.

### 4. Tests & Token-Efficiency Evaluation
- In `tests/cli_test.blood`:
  - Test `hemo capabilities` returns exit 0, valid JSON, `functions.len() == eval.function_count()`, includes `SUM`/`VLOOKUP`, and `commands` matches `commands.command_specs()`.
  - Test `hemo mutate --stdin` via `MockStdio` with comments, blank lines, CRLF, multi-sheet + formula edits, and verify atomic rollback on mid-batch error (file untouched).
  - Test `hemo mutate --script <path>` via `MockFs` with a **500-command batch** building a multi-sheet table + formulas in a single atomic transaction, verifying exact saved state and `mutations_applied`.
  - Test `hemo mutate` usage errors (`--stdin` + `--script`, `--cmd` + `--stdin`, empty stdin -> exit 2).
  - Test `hemo read --range A1:D50 --compact` vs default `hemo read --range A1:D50`:
    - Assert all values/formulas/errors/non-default styles are preserved accurately.
    - Assert compact JSON byte length is significantly smaller (e.g., at least 40% smaller on a 50-cell mostly-default-styled range).
- In `tests/e2e/parity_test.blood`:
  - Add an end-to-end test verifying `hemo capabilities` command count stays synchronized with the central command registry.
- **Real binary evaluation:**
  - Rebuild release `hemo.exe` (`scripts/build-windows.ps1 -Release`).
  - Run `hemo.exe capabilities`, `hemo.exe read benchmarks/workbooks/w2_medium_model.hemo --range A1:F50` vs `--compact`, and report exact JSON byte reduction (%) in `HANDOFF_LOG.md`.
  - Run a real PowerShell pipe into `hemo.exe mutate <temp.hemo> --stdin` and verify exit 0 + `hemo.exe check` exit 0.

### 5. Documentation & Hygiene
- Update `docs/CONTRACTS.md` (§4) and `README.md` with the new flags and `capabilities` subcommand.
- Pure CLI adapter over existing engine/eval/commands/effects; no `"Excel"` naming; no mouse/pointer code.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped)
- `powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1 -Release` -> exit 0
- Record `--compact` byte-reduction %, `capabilities` function/command counts, and 500-command `--script`/`--stdin` verification in `HANDOFF_LOG.md`.
