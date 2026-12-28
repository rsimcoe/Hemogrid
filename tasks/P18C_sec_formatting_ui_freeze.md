# Task P18C: Native UI Rendering for SEC Formatting (`Center Across Selection`, Double Underlines, Indent, Text Color, Italic) & Freeze Panes

## Objective
Render all Phase 18B SEC & Wall Street formatting primitives cleanly in Hemogrid's keyboard-only native UI (`src/ui/native/`), and add keyboard-driven **Freeze Panes** (`:freeze [A1]`, `:unfreeze`) so financial analysts can scroll large models while keeping row/column headers locked in view.

## Prerequisites
- Task `P18B` completed and verified (`blood.exe check`, `lint`, `test` all pass).

## Allowed Files
- `src/commands/commands.blood` (add view-preference commands `freeze` and `unfreeze`, `UiHints` freeze fields; rejected in `hemo mutate` like `gridlines`)
- `src/ui/state/state.blood` (`UiState.freeze_rows`, `UiState.freeze_cols`, `ViewportSnapshot.freeze_rows`/`freeze_cols`, frozen-aware scrolling/viewport mapping, help entries)
- `src/ui/native/view.blood` (`FrameView.freeze_rows`/`freeze_cols`, `CellView` style propagation)
- `src/ui/native/app.blood` (render `BorderPreset` incl. double accounting underline, `align:center-across` spanning, `indent:<0-4>`, `fg:#RRGGBB`, `italic`, and frozen header rows/cols)
- `src/ui/native/menubar.blood` (append `Freeze Panes` / `Unfreeze Panes` at end of `View` menu, preserving all existing indices!)
- `docs/CONTRACTS.md` (§3 `UiHints` freeze fields and `freeze`/`unfreeze` view commands)
- `tests/commands_test.blood`
- `tests/ui_state_test.blood`
- `tests/ui_native_test.blood`
- `tests/e2e/parity_test.blood` (command count `32 -> 34`)
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/eval/`, `src/codec/`, `src/engine/`, or `src/effects/`. Do NOT break any of the 6 golden fixtures in `tests/golden/*.txt`.

## Requirements

### 1. Native UI Rendering of SEC Formatting (`src/ui/native/app.blood`)
1. **Text Color (`style.fg`) & Italic (`style.italic`):**
   - When cell is NOT an error cell and `style.fg` is `.Some(hex)`, parse with `parse_fill(style.fg)` and use as foreground text color; error cells still use `color_error()`.
   - Inspect Blood 0.0.19's `ui` package for `FACE_ITALIC` / `FACE_BOLD_ITALIC` constants: use them when `style.italic == true` (if Blood 0.0.19 `ui` does not expose italic faces, fall back cleanly to `FACE_BOLD`/`FACE_REGULAR` and note it in `HANDOFF_LOG.md` — `italic` is still preserved in `.hemo 1` and JSON!).
2. **Indentation (`style.indent`):**
   - Left text padding = `4.0 + (indent.to_f32() * 12.0)` (for `indent` in `0..=4`), right padding `4.0`, vertical padding `2.0`.
3. **Accounting Underlines & Subtotal Borders (`style.border`):**
   - Render crisp `1.0pt` horizontal rule strips inside the cell box using `color_text()` (or a subtle high-contrast rule color) so they stand out cleanly above gridlines:
     - `.Top`: 1pt horizontal rule at top edge of cell.
     - `.Bottom`: 1pt horizontal rule at bottom edge of cell.
     - `.Subtotal`: 1pt rule at top edge + 1pt rule at bottom edge.
     - `.Total`: 1pt rule at top edge + **double accounting underline** at bottom (two 1pt horizontal rules separated by a 2pt vertical gap!).
4. **`Center Across Selection` (`Alignment.CenterAcross`) — Pure Helper + Renderer:**
   - Add a pure, unit-testable helper `pub fn center_across_span_end(row_cells: Vec<CellView>, start_idx: u64) -> u64`:
     - Starting at visible column index `start_idx`, if `row_cells[start_idx].style.align == .CenterAcross` and `row_cells[start_idx].display.len() > 0`:
       - Advance `end_idx` while `end_idx + 1 < row_cells.len()` and `row_cells[end_idx + 1].style.align == .CenterAcross` and `row_cells[end_idx + 1].display.len() == 0`.
       - Return `end_idx`.
     - Otherwise return `start_idx`.
   - When `end_idx > start_idx` in `draw_grid_cells`:
     - Render ONE visual box spanning the summed pixel width of columns `start_idx..=end_idx` with `text_align: .Center` (suppressing internal vertical gridlines inside that visual span; if any cell inside `start_idx..=end_idx` is the active cell or selected, highlight the span's border cleanly!).
     - Advance the column draw loop past `end_idx`.
     - Remember: every cell `start_idx..=end_idx` remains 100% independently addressable in the engine/state—NO merged cells!

### 2. Freeze Panes (`:freeze [A1]`, `:unfreeze`) (`src/commands/`, `src/ui/state/`, `src/ui/native/`)
- Register 2 view-preference commands in `src/commands/commands.blood` (total commands `32 -> 34`, both `mutate_allowed: false` like `gridlines`):
  - `freeze [A1]` — freezes rows `< addr.row` and columns `< addr.col`. When `[A1]` is omitted, defaults to `session.active` (e.g., cursor on `B2` -> `:freeze` freezes row 1 and column A!). Returns `UiHints.freeze: Option<(u32, u32)>` (`.Some((rows, cols))`).
  - `unfreeze` — clears freeze panes (`UiHints.freeze = .Some((0, 0))`).
- In `src/ui/state/state.blood`:
  - Add `pub freeze_rows: u32` and `pub freeze_cols: u32` (default `0`) to `UiState` and `ViewportSnapshot`.
  - Apply `hints.freeze` in `apply_command_result`.
  - When rendering visible rows/cols in `render_snapshot`, always pin frozen rows `0..freeze_rows` at the top and frozen cols `0..freeze_cols` at the left, followed by the scrolled viewport rows/cols!
  - Do NOT change `render_text()` or `build_status_line()` when `freeze_rows == 0 && freeze_cols == 0` so all 6 golden fixtures in `tests/golden/*.txt` pass byte-for-byte!
- In `src/ui/native/menubar.blood`:
  - Append `Freeze Panes` (`"freeze"`) and `Unfreeze Panes` (`"unfreeze"`) at the end of the `View` menu (preserving all existing `View` menu indices!).

### 3. Tests
- `tests/commands_test.blood`: test `:freeze`, `:freeze B3`, `:unfreeze`, `mutate_allowed == false`, command count `34`.
- `tests/ui_state_test.blood`: test frozen rows/cols remain pinned in `ViewportSnapshot` when scrolling down to row 50 / right to col M; `:unfreeze` restores normal scrolling; all 6 golden fixtures pass unchanged.
- `tests/ui_native_test.blood`: test `center_across_span_end` (spanning empty neighbors, stopping at non-empty cell or non-`CenterAcross` cell), `BorderPreset.Total` / `fg` / `indent` rendering in `ui.Scene`, and `View` menu Freeze/Unfreeze actions.

### 4. Hygiene
- Strictly NO mouse/pointer handlers and NO `"Excel"` naming.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped; all 6 golden fixtures untouched)
- `powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1 -Release` -> exit 0
- Smoke-test `hemo.exe capabilities` confirming **49 functions, 34 commands**.
- Append handoff entry to `HANDOFF_LOG.md`.
