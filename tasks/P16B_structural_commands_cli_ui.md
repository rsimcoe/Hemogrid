# Task P16B: Structural Edit Commands (`:row-insert`, `:row-delete`, `:col-insert`, `:col-delete`), CLI & UI Wiring

## Objective
Expose Phase 16A's structural row/column insert and delete operations through Hemogrid's single semantic command registry (`src/commands/commands.blood`), headless `hemo` CLI (`mutate` allowlist + `capabilities`), and keyboard-only native UI (`Edit` menu + help/completion).

## Prerequisites
- Task `P16A` completed and verified (`blood.exe check`, `lint`, `test` all pass).

## Allowed Files
- `src/commands/commands.blood`
- `src/cli/main.blood` (only if `mutate` allowlist or help text needs updating; note P14C moved `command_mutate_allowed` to `src/commands/commands.blood`, so check first!)
- `src/ui/state/state.blood` (help overlay entries for the 4 new commands, if help entries are listed there)
- `src/ui/native/menubar.blood` (append 4 structural items to the end of the `Edit` menu)
- `docs/CONTRACTS.md` (§3/§4 document the 4 new commands)
- `docs/PRODUCT_GUIDE.md` (§9 move row/col insertion and deletion with reference rewriting from Deferred to Included)
- `README.md` (document `:row-insert`, `:row-delete`, `:col-insert`, `:col-delete` in Command & Edit menu sections)
- `tests/commands_test.blood`
- `tests/cli_test.blood`
- `tests/ui_native_test.blood`
- `tests/e2e/parity_test.blood`
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/eval/`, `src/codec/`, `src/engine/`, or `src/effects/`.

## Requirements

### 1. Semantic Commands (`src/commands/commands.blood`)
Register 4 new commands in the central command table (bringing command count from 28 -> **32**, all marked `mutate_allowed: true` so `hemo mutate` and `hemo capabilities` pick them up automatically!):
1. **`row-insert [row] [count]`**
   - `row` (optional): 1-based row number (`1..1048576`), parsed via `model.parse_row`; defaults to `session.active.row` (the active cell's row).
   - `count` (optional): positive integer (`1..10000` or `u32 >= 1`); defaults to `1`.
   - Reject extra args with `E_USAGE`, invalid row with `E_INVALID_ROW`/`E_INVALID_ARG`, invalid/zero count with `E_INVALID_ARG`.
   - Calls `engine.insert_rows(mut session.engine, row, count)`.
   - JSON payload: `{"sheet": "<name>", "row": <1-based>, "count": <count>, "mutations_applied": <n>}`.
   - Marks `session.dirty = true` when `mutations_applied > 0`.
2. **`row-delete [row] [count]`**
   - Same argument grammar and defaults as `row-insert`.
   - Calls `engine.delete_rows(mut session.engine, row, count)`.
   - JSON payload: `{"sheet": "<name>", "row": <1-based>, "count": <count>, "mutations_applied": <n>}`.
3. **`col-insert [col] [count]`**
   - `col` (optional): uppercase column letters (`A..XFD`), parsed via `model.parse_col`; defaults to `session.active.col` (the active cell's column).
   - `count` (optional): positive integer (`>= 1`); defaults to `1`.
   - Calls `engine.insert_cols(mut session.engine, col, count)`.
   - JSON payload: `{"sheet": "<name>", "col": "<Col>", "count": <count>, "mutations_applied": <n>}`.
4. **`col-delete [col] [count]`**
   - Same argument grammar and defaults as `col-insert`.
   - Calls `engine.delete_cols(mut session.engine, col, count)`.
   - JSON payload: `{"sheet": "<name>", "col": "<Col>", "count": <count>, "mutations_applied": <n>}`.

- Verify Tab completion (`complete` / `complete_with_session`) completes `row-` -> `row-delete`, `row-insert` and `col-` -> `col-delete`, `col-insert` deterministically!

### 2. Native UI Menu & Help Wiring (`src/ui/native/menubar.blood`, `src/ui/state/state.blood`)
- In `src/ui/native/menubar.blood`:
  - Append 4 items at the **end** of the `Edit` menu (preserving all existing `Edit` menu item indices unchanged so no existing keyboard menu tests break!):
    - `Insert Row` -> dispatches `"row-insert"`
    - `Delete Row` -> dispatches `"row-delete"`
    - `Insert Column` -> dispatches `"col-insert"`
    - `Delete Column` -> dispatches `"col-delete"`
- In `src/ui/state/state.blood`:
  - Add concise help entries for `:row-insert`, `:row-delete`, `:col-insert`, `:col-delete` (verify all 6 golden fixtures in `tests/golden/*.txt` still pass byte-for-byte — check `tests/golden/help_overlay.txt`! If adding entries to the help overlay changes `tests/golden/help_overlay.txt`, do NOT break golden tests: check how P9E handled `help_overlay.txt` first!).

### 3. Documentation (`docs/CONTRACTS.md`, `docs/PRODUCT_GUIDE.md`, `README.md`)
- Document the 4 commands in `docs/CONTRACTS.md` and `README.md`.
- Move row/column insertion & deletion with reference rewriting from Deferred to Included in `docs/PRODUCT_GUIDE.md` §9.

### 4. Tests
- `tests/commands_test.blood`:
  - Update command count assertion (`28 -> 32`), test all 4 commands with default active cell, explicit row/col, explicit count, invalid args (`E_USAGE`/`E_INVALID_ARG`/`E_INVALID_ROW`/`E_INVALID_COL`), completion (`row-`, `col-`), and `undo`/`redo`.
- `tests/cli_test.blood`:
  - Test `hemo mutate` with `row-insert`, `row-delete`, `col-insert`, `col-delete` (including cross-sheet formula rewriting and `hemo check` exit 0), and verify `hemo capabilities` reports **32 commands** with all 4 marked `mutate_allowed: true`.
- `tests/ui_native_test.blood`:
  - Test the 4 new `Edit` menu actions execute cleanly through the shared command layer.
- `tests/e2e/parity_test.blood`:
  - Update command-count assertion (`28 -> 32`) and add a UI-vs-CLI parity test for `:row-insert` / `:col-insert` / `:row-delete` / `:col-delete` + undo.

### 5. Hygiene
- Strictly NO mouse/pointer handlers and NO `"Excel"` naming.
- One semantic core: CLI and UI both dispatch through `src/commands/commands.blood` -> `src/engine/engine.blood`.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped; all 6 golden fixtures pass)
- `powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1 -Release` -> exit 0
- Smoke-test `hemo.exe capabilities` confirming **48 functions, 32 commands**.
- Append handoff entry to `HANDOFF_LOG.md`.
