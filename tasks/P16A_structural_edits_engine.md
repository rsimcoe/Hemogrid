# Task P16A: Row/Column Insert & Delete Engine, Formula Reference Rewriting & Undo/Redo

## Objective
Implement atomic, undoable **row and column insertion and deletion** in the core engine (`src/engine/engine.blood`), backed by a pure, sheet-aware **formula reference rewriter** in `src/formula/formula.blood` and a clean `PrimitiveMutation.ReplaceSheet` primitive in `src/model/core.blood`.

When rows or columns are inserted or deleted on a sheet:
- Cell inputs, cell styles, and row heights / column widths on that sheet shift deterministically.
- **Both relative and absolute (`$`) references** in formulas (on the target sheet AND in cross-sheet formulas on every other sheet referencing the target sheet) are rewritten cleanly, with ranges expanding on interior inserts, shrinking on partial deletes, and collapsing to `#REF!` when a target cell or entire range is deleted.
- Single-step `undo` / `redo` restores the exact prior workbook (all sheets, deleted cells/styles/dimensions, and original formula text) and exact evaluated values.

## Prerequisites
- Phase 15 (`P15A`–`P15C`) completed and verified (`blood.exe check`, `lint`, `test` all pass).

## Allowed Files
- `docs/CONTRACTS.md` (§1 `PrimitiveMutation`: add `ReplaceSheet { sheet: SheetId, data: Sheet }`; §3 diagnostic code `E_BOUNDS`)
- `src/model/core.blood` (add `ReplaceSheet` variant to `PrimitiveMutation`)
- `src/formula/formula.blood` (add `StructuralEdit` enum + `rewrite_formula_structural`)
- `src/engine/engine.blood` (`insert_rows`, `delete_rows`, `insert_cols`, `delete_cols`, `ReplaceSheet` handling in `apply_one`/`capture_before`, free wrappers)
- `tests/formula_test.blood`
- `tests/engine_test.blood`
- `HANDOFF_LOG.md`

Do NOT modify `src/deps/`, `src/eval/`, `src/codec/`, `src/commands/`, `src/cli/`, `src/effects/`, or `src/ui/`.

## Requirements

### 1. Contract & Model Primitive (`docs/CONTRACTS.md`, `src/model/core.blood`)
- Add to `PrimitiveMutation` in `src/model/core.blood`:
  ```blood
  ReplaceSheet { sheet: SheetId, data: Sheet }
  ```
- Document `ReplaceSheet` in `docs/CONTRACTS.md` §1 and `E_BOUNDS` in §3.

### 2. Pure Formula Reference Rewriter (`src/formula/formula.blood`)
Add a pure structural-edit descriptor and token-preserving formula rewriter:
```blood
@derive(Copy, Eq)
pub enum StructuralOp {
    InsertRows { at: u32, count: u32 }
    DeleteRows { at: u32, count: u32 }
    InsertCols { at: u32, count: u32 }
    DeleteCols { at: u32, count: u32 }
}

pub fn rewrite_formula_structural(
    source: str,
    owner_sheet_name: str,
    target_sheet_name: str,
    op: StructuralOp,
) -> Result<str, model.Diagnostic>
```
**Exact rewriting rules:**
1. Validate via `parse_formula(source)` first (invalid formula returns `.Err(d)`).
2. Tokenize `source` and rebuild the string preserving all whitespace, function names, string literals, operators, and unrelated sheet references verbatim.
3. **Sheet matching:** A reference is rewritten ONLY if:
   - It has **no** sheet prefix AND `model.sheet_names_equal_ci(owner_sheet_name, target_sheet_name)`, OR
   - It has a sheet prefix `Sheet!` / `'Sheet'!` AND `model.sheet_names_equal_ci(decoded_prefix_sheet, target_sheet_name)`.
   - Otherwise, preserve the token(s) untouched.
4. **Absolute `$` markers ARE preserved AND coordinates STILL shift** on structural edits (unlike copy/paste `translate_formula`, inserting a row at row 3 moves `$B$5` to `$B$6`!).
5. **Single cell reference (`ref`, optionally preceded by `Sheet!`):**
   - `InsertRows { at, count }`: if `ref.row >= at`, `new_row = ref.row + count`. If `new_row >= MAX_ROW_COUNT`, replace the entire reference (including its `Sheet!` prefix if present) with `#REF!`.
   - `DeleteRows { at, count }`:
     - If `ref.row >= at && ref.row < at + count`: replace the entire reference (including its `Sheet!` prefix if present) with `#REF!`.
     - Else if `ref.row >= at + count`: `new_row = ref.row - count`.
   - `InsertCols` / `DeleteCols`: identical rules on `ref.col` against `MAX_COL_COUNT`.
6. **Range reference (`start:end`, optionally preceded by `Sheet!`):**
   - Inspect the affected axis (`row` for row ops, `col` for col ops). Handle both normalized (`A2:A10`) and reversed (`A10:A2`) endpoints by tracking `lo = min(a, b)`, `hi = max(a, b)`, preserving each endpoint's `$` markers and orientation:
   - **Insert `count` at `at`:**
     - If `at <= lo`: `lo += count`, `hi += count` (range shifts intact).
     - Else if `at <= hi`: `hi += count` (inserting *inside* a range expands it, e.g., insert row 5 inside `B2:B10` -> `B2:B11`).
     - Else (`at > hi`): unchanged.
     - If `hi >= MAX_ROW_COUNT` (or `MAX_COL_COUNT`) -> replace entire range (including `Sheet!` prefix) with `#REF!`.
   - **Delete `count` at `at` (`del_end = at + count - 1`):**
     - If `at <= lo && del_end >= hi` (entire range deleted) -> replace entire range (including `Sheet!` prefix) with `#REF!`.
     - Else if `del_end < lo`: `lo -= count`, `hi -= count`.
     - Else if `at > hi`: unchanged.
     - Else (partial overlap):
       - `new_lo = if lo < at { lo } else { at }`
       - `new_hi = if hi <= del_end { at - 1 } else { hi - count }`
       - (Always valid: `new_lo <= new_hi` because the entire range was not deleted.)

### 3. Engine Structural Operations (`src/engine/engine.blood`)
Add pure, atomic, undoable methods (plus free-function wrappers):
- `pub fn Engine.insert_rows(mut e: Engine, at_row: model.Row, count: u32) -> TransactionResult`
- `pub fn Engine.delete_rows(mut e: Engine, at_row: model.Row, count: u32) -> TransactionResult`
- `pub fn Engine.insert_cols(mut e: Engine, at_col: model.Col, count: u32) -> TransactionResult`
- `pub fn Engine.delete_cols(mut e: Engine, at_col: model.Col, count: u32) -> TransactionResult`

**Exact Engine Behavior:**
1. **Validation (reject with 0 mutations applied):**
   - `count == 0` -> `rejected("E_INVALID_ARG", "Count must be at least 1")`.
   - `at + count > MAX_ROW_COUNT` (or `MAX_COL_COUNT`) -> `rejected("E_BOUNDS", "Structural edit exceeds grid bounds")`.
   - On **Insert**: check all populated `inputs`, `styles`, and `row_heights` (or `col_widths`) on the active sheet; if any existing entry at `pos >= at` would shift to `pos + count >= MAX_ROW_COUNT` (or `MAX_COL_COUNT`), reject atomically with `E_BOUNDS` before mutating anything!
2. **Shift target sheet data (sparse):**
   - Build a fresh `Sheet` for the active sheet:
     - `inputs`: for `(addr, inp)`:
       - Insert: if `pos >= at`, move to `pos + count`; else keep.
       - Delete: if `at <= pos < at + count`, drop; else if `pos >= at + count`, move to `pos - count`; else keep.
     - `styles`: apply the exact same shift/drop rules.
     - `row_heights` (for row ops) or `col_widths` (for col ops): apply the exact same shift/drop rules (other axis preserved verbatim).
3. **Rewrite formulas across ALL sheets in `e.workbook.sheets`:**
   - On every sheet `s` (including the shifted active sheet AND all other sheets), for every `.Formula(src)` cell, run `formula.rewrite_formula_structural(src, s.name, target_sheet_name, op)`.
   - Replace the formula string whenever it changed.
4. **Commit via `PrimitiveMutation.ReplaceSheet`:**
   - Emit `ReplaceSheet { sheet: sid, data: new_sheet }` for every sheet whose contents changed (always including the active sheet if anything shifted/dropped or even if empty? Note: if a sheet is completely unchanged—e.g. inserting a row below all populated cells with no formulas referencing >= `at`—either record 0 mutations or cleanly handle no-op; **preferred:** if no sheet in the workbook changed at all, return `committed: true, mutations_applied: 0` cleanly!).
   - In `apply_one`: `.ReplaceSheet { sheet, data }` replaces `e.workbook.sheets[idx] = data.clone()`, and mark `is_sheet_mutation(.ReplaceSheet { .. }) = true` so `commit`, `undo`, and `redo` run `recalc_all(mut e)` automatically!
   - In `capture_before`: `.ReplaceSheet { sheet, .. }` captures `ReplaceSheet { sheet, data: e.workbook.sheets[idx].clone() }`.

### 4. Tests
- In `tests/formula_test.blood`:
  - Test `rewrite_formula_structural` for: relative & `$` absolute refs on insert/delete rows/cols; range expansion on interior insert; range shift on before-range insert; range partial-overlap shrink on delete; full-range delete -> `#REF!`; deleted cell -> `#REF!`; cross-sheet `'Q1 Budget'!B2:B10` rewritten when `target == "Q1 Budget"` and untouched when `target == "Other"`; overflow past `1048576` / `XFD` -> `#REF!`.
- In `tests/engine_test.blood`:
  - Test `insert_rows`, `delete_rows`, `insert_cols`, `delete_cols` shifting inputs, styles, `row_heights`/`col_widths`, rewriting same-sheet & cross-sheet formulas, producing `#REF!` on deleted targets, rejecting `count == 0` (`E_INVALID_ARG`) and overflow (`E_BOUNDS`), and **exact `undo`/`redo` restoration** of deleted cells, styles, and pre-rewrite formulas across multiple sheets!

### 5. Hygiene
- Pure model/formula/engine, zero host effects, no `"Excel"` naming, no mouse/pointer references.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped)
- `powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1 -Release` -> exit 0
- Append handoff entry to `HANDOFF_LOG.md`.
