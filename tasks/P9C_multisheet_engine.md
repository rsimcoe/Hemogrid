# Task P9C: Multi-Sheet & Cross-Sheet Calculation Engine

## Objective
Upgrade `src/engine/engine.blood` so the calculation engine evaluates, caches, tracks dependencies, and supports atomic undo/redo across multiple sheets and cross-sheet formulas.

## Prerequisites
- Tasks `P9A` and `P9B` completed.

## Allowed Files
- `src/engine/engine.blood`
- `tests/engine_test.blood`
- `tests/property/engine_parity_test.blood`
- `tests/property/undo_redo_test.blood`
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/eval/`, `src/commands/`, `src/cli/`, or `src/ui/`.

## Requirements

### 1. Per-Sheet Engine State (`src/engine/engine.blood`)
- Change `Engine.values` from `Map<model.CellAddr, model.Value>` to `Map<model.CellKey, model.Value>`.
- Change `Engine.asts` from `Map<model.CellAddr, model.Expr>` to `Map<model.CellKey, model.Expr>`.
- Update `EngineLookup` (`eval.ValueLookup` impl):
  - Holds `sheet: model.SheetId` plus workbook sheet-name lookup and `values` map.
  - `get_value(addr)` reads `CellKey { sheet: self.sheet, addr }`.
  - `get_sheet_value(sheet_name, addr)` resolves `sheet_name` case-insensitively via `workbook.find_sheet_index(sheet_name)`:
    - If found (`id`), reads `CellKey { sheet: id, addr }` (defaulting to `Value.Empty` if blank).
    - If not found, returns `Value.Error(.Ref)`.

### 2. Multi-Sheet & Cross-Sheet Recalculation
- `recalc_all(mut e)` clears `values`, `asts`, `graph`, then iterates all sheets `0..e.workbook.sheets.len()`:
  - Parses all formula inputs across all sheets.
  - Uses `formula.extract_all_refs(ast)` and `deps.set_sheet_dependencies(...)` to register both local and cross-sheet `CellKey` / `(SheetId, Range)` dependencies (unresolved sheet names register no edge and evaluate to `#REF!`).
  - Runs `graph.recalc_plan` across all formula cells so cross-sheet formulas evaluate in true topological order and cross-sheet cycles (`Sheet1!A1` <-> `Sheet2!A1`) produce `#CIRC!` + `E_CIRCULAR_REF` diagnostics!
- Incremental recalculation:
  - Editing `Sheet2!B2` dirties and recalculates dependents on `Sheet2` AND any formulas on `Sheet1` (or other sheets) referencing `Sheet2!B2` or a range containing it!
  - Property invariant: incremental recalc MUST equal full `recalc_all` across multi-sheet workbooks with cross-sheet formulas.

### 3. Sheet Lifecycle Operations (Pure, Atomic, Undoable)
- `Engine.add_sheet(mut e: Engine, name: Option<str>) -> TransactionResult`:
  - If `name` is `.None`, auto-generate the first unused `"Sheet2"`, `"Sheet3"`, ... (case-insensitive check).
  - Validate with `model.is_valid_sheet_name` (`E_INVALID_SHEET_NAME`) and uniqueness (`E_DUPLICATE_SHEET`).
  - Append sheet, set `workbook.active_sheet` to the new sheet's `SheetId`, record `UndoEntry` (`before: [RemoveSheet { index }]`, `after: [AddSheet { index, sheet }]`), clear `redo_stack`, run recalc (in case an existing formula already referenced that sheet name!).
- `Engine.delete_sheet(mut e: Engine, target: model.SheetId) -> TransactionResult`:
  - If `e.workbook.sheets.len() <= 1`, reject with diagnostic `E_LAST_SHEET` and `committed: false`.
  - If `target` out of bounds, reject with `E_SHEET_NOT_FOUND`.
  - Capture full removed `Sheet` in `UndoEntry` (`before: [AddSheet { index, sheet: removed }]`, `after: [RemoveSheet { index }]`) so `undo()` restores all its cells, styles, widths, and heights!
  - Remove sheet, clamp `workbook.active_sheet` safely, run `recalc_all` so `CellKey` indices and any formulas pointing to the deleted sheet update cleanly (`#REF!`).
- `Engine.rename_sheet(mut e: Engine, target: model.SheetId, new_name: str) -> TransactionResult`:
  - Validate bounds (`E_SHEET_NOT_FOUND`), name (`E_INVALID_SHEET_NAME`), and case-insensitive uniqueness against other sheets (`E_DUPLICATE_SHEET`).
  - Update `sheet.name`, record `UndoEntry` (`RenameSheet` before/after), run `recalc_all` so cross-sheet formulas re-resolve cleanly (stale old-name refs evaluate to `#REF!`; refs matching the new name resolve).
- `Engine.select_sheet(mut e: Engine, target: model.SheetId) -> Result<model.SheetId, model.Diagnostic>`:
  - Validate bounds (`E_SHEET_NOT_FOUND`), set `e.workbook.active_sheet = target` (view navigation; does NOT push undo).
- Accessors:
  - `Engine.sheet_names(e: Engine) -> Vec<str>`
  - `Engine.active_sheet_id(e: Engine) -> model.SheetId`
  - `Engine.active_sheet_name(e: Engine) -> str`
  - `Engine.find_sheet(e: Engine, query: str) -> Option<model.SheetId>` (resolves by case-insensitive name first, or 1-based positive integer index if numeric).
- Existing single-sheet methods (`cell_value`, `cell_input`, `cell_display`, `set_input`, `clear_range`, `apply_format`, `copy_range`, `paste`, `inspect`, `explain`, etc.) continue operating on `e.workbook.active_sheet` so all existing callers stay compatible.

### 4. Hygiene
- Pure engine only: NO file I/O, clock, or stdio.
- No `"Excel"` naming anywhere.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped)
- `blood.exe build cli.main -o hemo.exe` -> exit 0
- New tests in `tests/engine_test.blood` and property tests verify:
  - Independent cell namespaces across sheets (`Sheet1!A1` vs `Sheet2!A1`).
  - Cross-sheet incremental recalc: editing `Sheet2!A1` updates `Sheet1!B1` (`=Sheet2!A1*2`) and `Sheet1!B2` (`=SUM(Sheet2!A1:A5)`).
  - Cross-sheet circular dependency (`Sheet1!A1` = `=Sheet2!A1`, `Sheet2!A1` = `=Sheet1!A1`) yields `#CIRC!` + `E_CIRCULAR_REF`.
  - `add_sheet`, `rename_sheet`, `delete_sheet` + `undo()` / `redo()` restore exact workbook state and values.
  - Deleting a referenced sheet causes dependents to evaluate to `#REF!`, and `undo()` restores both the sheet and the dependent's calculated value!
  - `E_LAST_SHEET`, `E_DUPLICATE_SHEET`, `E_INVALID_SHEET_NAME`, `E_SHEET_NOT_FOUND`.
- Append handoff entry to `HANDOFF_LOG.md`.
