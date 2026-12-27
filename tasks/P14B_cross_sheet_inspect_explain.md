# Task P14B: Cross-Sheet `inspect` & `explain` (`CellKey` Traces Across Sheets)

## Objective
Upgrade `Engine.inspect` and `Engine.explain` (and their command/CLI JSON payloads) so agents and humans can trace precedents, subscribed ranges, dependents, evaluation steps, and error origins **across sheets** in multi-sheet financial workbooks (e.g., `Assumptions!B2` -> `Revenue!C5` -> `Summary!D10`).

Currently, `InspectResult` and `ExplainStep` only carry `CellAddr` (active-sheet scoped), so cross-sheet precedents and error origins silently stop at the sheet boundary.

## Prerequisites
- Task `P14A` completed and verified (`blood.exe check`, `lint`, `test` all pass).

## Allowed Files
- `docs/CONTRACTS.md` (document cross-sheet `inspect`/`explain` JSON fields in §3/§4)
- `src/engine/engine.blood`
- `src/commands/commands.blood`
- `src/cli/main.blood` (only if needed for `inspect`/`explain` envelope handling)
- `tests/engine_test.blood`
- `tests/commands_test.blood`
- `tests/cli_test.blood`
- `tests/e2e/parity_test.blood`
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/eval/`, `src/codec/`, `src/effects/`, or `src/ui/`.

## Requirements

### 1. Sheet-Qualified Formatting Helper (`src/engine/engine.blood` or `src/commands/commands.blood`)
- Add a pure helper `format_sheet_ref(sheet_name: str, addr: model.CellAddr) -> str` and `format_sheet_range(sheet_name: str, range: model.Range) -> str`:
  - Format as `Sheet2!A1` when `sheet_name` is a simple unquoted identifier (`[A-Za-z_][A-Za-z0-9_]*`), or `'Q1 Budget'!A1` (doubling internal `'` as `''`) when it contains spaces or special characters—matching Hemogrid's exact cross-sheet formula grammar!

### 2. Cross-Sheet `InspectResult` (`src/engine/engine.blood`)
- Extend `InspectResult` **additively** (keeping existing same-sheet `addr`, `precedents`, `ranges`, `dependents` fields intact so no existing callers break, while adding cross-sheet fields):
  ```blood
  pub struct SheetRangeRef {
      pub sheet: model.SheetId
      pub sheet_name: str
      pub range: model.Range
  }

  pub struct SheetCellInfo {
      pub sheet: model.SheetId
      pub sheet_name: str
      pub addr: model.CellAddr
  }
  ```
  - Add to `InspectResult`:
    - `pub sheet: model.SheetId`
    - `pub sheet_name: str`
    - `pub all_precedents: Vec<SheetCellInfo>` (direct precedents across all sheets, sorted deterministically by `(sheet, row, col)`)
    - `pub all_ranges: Vec<SheetRangeRef>` (subscribed ranges across all sheets, sorted deterministically by `(sheet, start, end)`)
    - `pub all_dependents: Vec<SheetCellInfo>` (dependents across all sheets, sorted deterministically by `(sheet, row, col)`)
  - Populate these using `e.graph.precedent_keys(key)` and `e.graph.dependents(key)` (which ALREADY return cross-sheet `CellKey` and `(SheetId, Range)`!).
  - Keep `precedents` / `ranges` / `dependents` populated with same-sheet entries for backward compatibility.

### 3. Cross-Sheet `ExplainResult` & `ExplainStep` (`src/engine/engine.blood`)
- Upgrade `trace_explain` and `find_error_origin` to traverse `model.CellKey` across sheets using `e.graph.precedent_keys(key)` + populated cells in subscribed ranges (`e.col_index` / `e.workbook.sheets[si].inputs`):
  - Add to `ExplainStep`:
    - `pub sheet: model.SheetId`
    - `pub sheet_name: str`
  - Add to `ExplainResult`:
    - `pub sheet: model.SheetId`
    - `pub sheet_name: str`
    - `pub error_origin_key: Option<SheetCellInfo>` (points to the exact `(sheet, sheet_name, addr)` where the error originated, even if it is on a different sheet!)
  - Keep `error_origin: Option<model.CellAddr>` set to `.Some(origin.addr)` so existing single-sheet callers remain 100% compatible.
  - Respect `MAX_EXPLAIN_STEPS = 256` and `MAX_EXPLAIN_DEPTH = 32` and cycle protection (`visited: Set<model.CellKey>`).

### 4. JSON Payloads in `src/commands/commands.blood` & `docs/CONTRACTS.md`
- In `inspect` JSON payload:
  - Keep existing keys (`addr`, `input`, `value`, `display`, `error`, `precedents`, `ranges`, `dependents`, `style`) so all existing CLI/command tests stay green.
  - Add:
    - `"sheet"`: active sheet name
    - `"ref"`: sheet-qualified cell reference (e.g., `"Summary!B4"`)
    - `"all_precedents"`: list of sheet-qualified strings (e.g., `["Assumptions!B2", "Revenue!C5"]`)
    - `"all_ranges"`: list of sheet-qualified range strings (e.g., `["'Q1 Data'!A2:A10"]`)
    - `"all_dependents"`: list of sheet-qualified strings
- In `explain` JSON payload:
  - Keep existing keys (`addr`, `input`, `value`, `display`, `error`, `error_origin`, `error_origin_code`, `steps`, `truncated`).
  - Add `"sheet"`, `"ref"`, and `"error_origin_ref"` (sheet-qualified string or `null`, e.g., `"Assumptions!B2"`).
  - On each step object in `"steps"`, keep `"addr"`, `"depth"`, `"input"`, `"value"`, `"display"`, `"error"` and add `"sheet"` and `"ref"`.
- Document these additive JSON fields clearly in `docs/CONTRACTS.md` (§3/§4).

### 5. Tests & Cross-Sheet Trace Evaluation
- In `tests/engine_test.blood`:
  - 3-sheet chain (`Assumptions!A1 = 0`, `Model!B2 = =10/Assumptions!A1`, `Summary!C3 = =Model!B2*2`):
    - Verify `inspect(Summary!C3)` reports `Model!B2` in `all_precedents`, and `inspect(Assumptions!A1)` reports `Model!B2` in `all_dependents`.
    - Verify `explain(Summary!C3)` traces `Summary!C3 -> Model!B2 -> Assumptions!A1` across all 3 sheets and identifies `error_origin_key` as `Model!B2` (`#DIV/0!`)!
  - Cross-sheet range trace: `Summary!A1 = =SUM('Q1 Data'!B2:B5)` where `'Q1 Data'!B4` has `=1/0` -> verify `explain(Summary!A1)` traces into `'Q1 Data'!B4` and identifies `'Q1 Data'!B4` as `error_origin_key`.
  - Cross-sheet circular reference trace (`Sheet1!A1 = =Sheet2!A1`, `Sheet2!A1 = =Sheet1!A1`) -> verify `explain` terminates cleanly with `#CIRC!` and zero infinite loops.
- In `tests/commands_test.blood`, `tests/cli_test.blood`, and `tests/e2e/parity_test.blood`:
  - Verify `hemo inspect <file> C3 --sheet Summary` and `hemo explain <file> C3 --sheet Summary` emit the exact cross-sheet JSON fields (`all_precedents`, `all_dependents`, `error_origin_ref`, step `sheet`/`ref`).

### 6. Hygiene
- Pure engine, zero host effects, no `"Excel"` naming, no mouse/pointer references.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped)
- `powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1 -Release` -> exit 0
- Smoke-test real `hemo.exe explain` on a 3-sheet workbook with a cross-sheet `#DIV/0!` and verify `error_origin_ref` in stdout JSON.
- Append handoff entry to `HANDOFF_LOG.md`.
