# Task P16C: Structural Edit Property Tests, Financial Model Revision Test & WinApp E2E

## Objective
Verify Phase 16's structural edits (`insert_rows`, `delete_rows`, `insert_cols`, `delete_cols`) under adversarial randomized sequences, on a realistic multi-sheet financial model revision, and end-to-end in the live Windows native UI via WinApp CLI.

## Prerequisites
- Tasks `P16A` and `P16B` completed and verified (`blood.exe check`, `lint`, `test` all pass).

## Allowed Files
- `tests/property/undo_redo_test.blood`
- `tests/conformance/finmodel_test.blood`
- `tests/winapp/09_structural_edits.ps1` (new)
- `HANDOFF_LOG.md`

Do NOT modify any files under `src/` (unless a genuine bug is discovered—if a bug is found, report it clearly rather than silently editing out-of-lane files!).

## Requirements

### 1. Seeded Property Test (`tests/property/undo_redo_test.blood`)
Add a seeded multi-sheet property test that runs 60+ randomized operations mixing:
- Cell literal edits (`Number`, `Text`, `Empty`)
- Same-sheet and cross-sheet formulas (including ranges like `=SUM(Sheet1!A1:C5)` and absolute refs `$A$1`)
- Formatting (`currency`, `bold`) and `row_height` / `col_width` edits
- `insert_rows`, `delete_rows`, `insert_cols`, `delete_cols` (with counts 1–3 on random sheets)

After **every** committed operation:
1. Assert `e.values` matches fresh `engine.Engine.new(e.workbook.clone()).values` bit-for-bit (`f64.to_bits`).
2. Save a snapshot of `(e.workbook.clone(), e.values.clone())`.
3. At the end of the sequence, `undo` all the way back to step 0, asserting exact `Workbook` equality AND bit-for-bit `values` equality at every step; then `redo` all the way forward, asserting exact `Workbook` and `values` equality at every step!

### 2. Financial Model Revision Conformance Test (`tests/conformance/finmodel_test.blood`)
Add a new test (`finmodel: structural row and column revision preserves model integrity and undo`) using the existing 5-sheet 3-Statement + DCF workbook:
1. Insert a new row on `IncomeStatement` inside the operating-expense block (e.g., `insert_rows` at row 5, count 1), populate a new line item, and verify:
   - Formulas on `IncomeStatement`, `BalanceSheet`, `CashFlow`, and `DCF` that referenced rows below row 5 shifted cleanly and produce zero `#REF!` errors.
   - Incremental `e.values` matches fresh full recalculation bit-for-bit.
2. Insert a column on `Assumptions` or `DCF`, verify formulas shift cleanly with zero `#REF!`.
3. Undo both structural edits + the line-item edit, and verify the workbook and all 5-year Balance Sheet tie-outs and DCF Enterprise Value match the original baseline bit-for-bit!

### 3. Keyboard-Only WinApp E2E Test (`tests/winapp/09_structural_edits.ps1`)
Create a new keyboard-only WinApp test script following `tests/winapp/01..08*.ps1` conventions (isolated temp `.hemo` workspace, `Stop-HemoSession` in `finally`, verified via `hemo.exe check` and `hemo.exe read`, zero mouse/pointer code):
- **Case 1 (`RowInsertAndDelete`):**
  - Seed `A1=10`, `A2=20`, `A3=30`, `A4==SUM(A1:A3)` (=60).
  - Move to `A2`, run `:row-insert` -> verify `A2` is empty, `A3=20`, `A4=30`, `A5==SUM(A1:A4)` (=60).
  - Enter `5` into `A2` -> verify `A5` recalculates to `65`.
  - Run `:row-delete 2` -> verify `A2=20`, `A3=30`, `A4==SUM(A1:A3)` (=60).
  - Press `u` (undo) -> verify `A5==SUM(A1:A4)` (=65) restored!
- **Case 2 (`ColInsertAndDelete`):**
  - Seed `A1=10`, `B1=20`, `C1==A1+B1` (=30).
  - Run `:col-insert B` -> verify `B1` empty, `C1=20`, `D1==A1+C1` (=30).
  - Run `:col-delete B` -> verify `B1=20`, `C1==A1+B1` (=30).
  - Save with `:w`, quit with `:q`, assert `hemo.exe check` exit 0 and exact saved cells via `hemo.exe read`.

### 4. Hygiene
- Strictly NO mouse/pointer handlers (`click`, `hover`, etc.) and NO `"Excel"` naming anywhere.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped)
- Run WinApp filter: `powershell -ExecutionPolicy Bypass -File tests/winapp/run_winapp_tests.ps1 -Filter 09_structural_edits` (via visible PowerShell host if needed for foreground focus) -> 1 passed, 0 failed, 0 orphan processes.
- Run full WinApp regression: `powershell -ExecutionPolicy Bypass -File tests/winapp/run_winapp_tests.ps1` -> 9/9 scripts passed, 0 failed, 0 orphans.
- Append handoff entry to `HANDOFF_LOG.md`.
