# Task P12A: Right-Align Numeric Formula Results (`Alignment.Auto`)

## Objective
Fix automatic cell alignment so that **any** cell whose evaluated value is a `model.Value.Number(_)` — including formulas such as `=SUM(A1:A5)` or `=B2*2` — right-aligns automatically when `style.align == Alignment.Auto`.

Currently, `src/ui/native/app.blood` checks `cv.input is .Number(_)`, which is `false` for `CellInput.Formula(...)` even when the engine evaluates the formula to a numeric `Value.Number(f64)`.

## Prerequisites
- Existing build and tests pass (`blood.exe check`, `blood.exe lint`, `blood.exe test`).

## Allowed Files
- `src/ui/state/state.blood`
- `src/ui/native/view.blood`
- `src/ui/native/app.blood`
- `tests/ui_state_test.blood`
- `tests/ui_native_test.blood`
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/eval/`, `src/codec/`, `src/engine/`, `src/commands/`, `src/cli/`, or any `tests/golden/*.txt` files.

## Requirements

### 1. Expose Evaluated `Value` on `VisibleCell` (`src/ui/state/state.blood`)
- Add `pub value: model.Value` to `@derive(Eq) pub struct VisibleCell` (NOTE: `model.Value` already derives `Eq` in `src/model/core.blood`):
  ```blood
  @derive(Eq)
  pub struct VisibleCell {
      pub addr: model.CellAddr
      pub input: model.CellInput
      pub value: model.Value
      pub display: str
      pub style: model.Style
      pub error: Option<model.ErrorCode>
  }
  ```
- In `UiState.render_snapshot`: `let value = engine.cell_value(state.session.engine, addr)` is already computed right before constructing `VisibleCell`. Pass `value: value` into the `VisibleCell` literal.
- Do **NOT** change `render_text()` or `build_status_line()` output — all 6 existing golden fixtures (`tests/golden/*.txt`) MUST remain untouched and pass byte-for-byte.

### 2. Propagate `value` into `CellView` (`src/ui/native/view.blood`)
- Add `pub value: model.Value` to `pub struct CellView`.
- In `build_cell_views(snapshot)`, populate `value: c.value.clone()`.

### 3. Resolve `Alignment.Auto` from Evaluated `Value` (`src/ui/native/app.blood`)
- In `draw_grid_cells`, change the `is_number` check from checking `cv.input` to checking `cv.value`:
  ```blood
  is_number = cv.value is .Number(_)
  ```
- Keep the existing precedence:
  ```blood
  if align == .Auto && is_number {
      align = .Right
  }
  ```
  So:
  - Literal numbers (`42`) -> `Value.Number(42.0)` -> right-aligned under `Auto`.
  - Numeric formulas (`=SUM(A1:A3)`, `=10+20`, `=AVERAGE(B1:B5)`) -> `Value.Number(...)` -> right-aligned under `Auto`.
  - Text formulas (`=CONCAT("a","b")`, `=UPPER("hi")`) -> `Value.Text(...)` -> left-aligned under `Auto`.
  - Error formulas (`=1/0`) -> `Value.Error(...)` -> left-aligned under `Auto`.
  - Explicit alignment styles (`align:left`, `align:center`, `align:right`) -> always override `Auto`.
- Extract a small pure helper `pub fn resolved_cell_alignment(style_align: model.Alignment, value: model.Value) -> model.Alignment` in `src/ui/native/app.blood` (used by `draw_grid_cells`) so it can be directly unit-tested in `tests/ui_native_test.blood` without duplicating logic.

### 4. Tests
- **`tests/ui_state_test.blood`:**
  - Verify `VisibleCell.value` for a literal number (`Value.Number`), a `=SUM(A1:A2)` formula (`Value.Number`), a `=CONCAT("a","b")` formula (`Value.Text`), and a `=1/0` formula (`Value.Error(Div0)`).
  - Verify all 6 golden snapshot tests continue passing unchanged.
- **`tests/ui_native_test.blood`:**
  - Verify `CellView.value` carries `Value.Number` for a `=SUM(...)` cell.
  - Verify `resolved_cell_alignment(.Auto, .Number(100.0)) == .Right`, `resolved_cell_alignment(.Auto, .Text("hi")) == .Left` (or `.Auto`), `resolved_cell_alignment(.Left, .Number(100.0)) == .Left`, and `resolved_cell_alignment(.Center, .Number(100.0)) == .Center`.

### 5. Hygiene
- Strictly NO mouse/pointer handlers anywhere.
- Strictly NO `"Excel"` naming anywhere.
- No formula evaluation or number formatting logic in `src/ui/`.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped)
- `blood.exe build cli.main -o hemo.exe` -> exit 0
- Append handoff entry to `HANDOFF_LOG.md`.
