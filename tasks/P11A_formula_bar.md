# Task P11A: Dedicated Top Formula Bar

## Objective
Replace the bottom-mounted Insert-mode editor overlay (`draw_editor_overlay`) with a permanent, dedicated **Formula Bar** row immediately beneath the top menu bar (`draw_menu_bar`) and above the spreadsheet grid (`draw_grid_cells`).

Outside Insert mode, the Formula Bar displays the active cell address (or Visual selection range) and the active cell's raw input/formula text. In Insert mode, the Formula Bar hosts Blood's live `v.field` editor control in place with zero vertical layout jump.

## Prerequisites
- Existing UI build and tests pass (`blood.exe check`, `blood.exe lint`, `blood.exe test`).

## Allowed Files
- `src/ui/native/view.blood`
- `src/ui/native/app.blood`
- `tests/ui_native_test.blood`
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/eval/`, `src/codec/`, `src/engine/`, `src/commands/`, `src/cli/`, or `src/ui/state/` (no state-machine or golden-snapshot changes are needed for P11A).

## Requirements

### 1. View Model (`src/ui/native/view.blood`)
- Add a plain presentation struct for the always-visible formula bar:
  ```blood
  pub struct FormulaBarView {
      pub addr: str
      pub text: str
      pub editing: bool
      pub field: Option<TextFieldBinding>
  }
  ```
- Add `pub fn formula_bar(snapshot: hemo_ui.state.ViewportSnapshot) -> FormulaBarView`:
  - `addr`:
    - When `snapshot.mode == .Visual` and `snapshot.selection` is `.Some(r)`, format as `commands.format_range(r)` (e.g. `"A1:C3"`).
    - Otherwise, `model.format_cell_addr(snapshot.active)` (e.g. `"B2"`).
  - `editing`: `snapshot.mode == .Insert`.
  - `text`:
    - When `snapshot.mode == .Insert`: `snapshot.editor_buffer.clone()`.
    - Otherwise: read the active cell from `hemo_ui.state.visible_cell(snapshot, snapshot.active)` and convert its `input` via `hemo_ui.state.input_to_edit_text(cell.input)` (returns `""` if absent/empty).
    - Do NOT reach into `engine` directly — derive `text` strictly from `ViewportSnapshot`.
  - `field`: `editor_field(snapshot)` (`.Some(TextFieldBinding)` in Insert mode, `.None` otherwise).
- Add `pub formula_bar: FormulaBarView` to `FrameView` and populate it in `frame_from_snapshot`.
- Keep `pub editor: Option<EditorOverlayView>` on `FrameView` populated via `editor_overlay(snapshot)` for backward compatibility with existing view-model tests.

### 2. Native Presentation Layout (`src/ui/native/app.blood`)
- **Layout constants:**
  - Add:
    ```blood
    pub const FORMULA_BAR_KEY: str = "formula-bar"
    pub const FORMULA_BAR_HEIGHT_PT: f32 = 32.0
    pub const FORMULA_NAME_BOX_WIDTH_PT: f32 = 88.0
    pub const FORMULA_FX_WIDTH_PT: f32 = 32.0
    ```
  - Update `viewport_for_window(w: f32, h: f32) -> (u16, u16)` so `chrome_h` includes `FORMULA_BAR_HEIGHT_PT`:
    ```blood
    let chrome_h = MENU_BAR_HEIGHT_PT + FORMULA_BAR_HEIGHT_PT + COL_HEADER_HEIGHT_PT + SHEET_BAR_HEIGHT_PT + STATUS_HEIGHT_PT
    ```
- **Focus ID wiring (CRITICAL):**
  - Because `v.field(EDITOR_FIELD_KEY, ...)` will now be rendered inside `v.row(FORMULA_BAR_KEY, ...)` instead of directly under `"root"`, update `field_id(key: str) -> ui.Id`:
    ```blood
    pub fn field_id(key: str) -> ui.Id {
        if key == EDITOR_FIELD_KEY {
            ui.key("root").child(FORMULA_BAR_KEY).child(key)
        } else {
            ui.key("root").child(key)
        }
    }
    ```
  - Verify that `COMMAND_FIELD_KEY`, `SEARCH_FIELD_KEY`, and `HELP_FIELD_KEY` remain directly under `"root"` and keep their existing focus IDs.
- **Dedicated Formula Bar renderer (`draw_formula_bar`):**
  - Render `draw_formula_bar(frame, mut v)` inside `draw()` immediately **after** `draw_menu_bar(state.menu, frame, mut v)` and **before** `draw_grid_cells(frame, mut v, grid_st)`.
  - Remove the `draw_editor_overlay(frame, mut v)` call from the bottom of `draw()` (and delete the unused `draw_editor_overlay` helper so `blood.exe lint` reports 0 findings).
  - Row structure (`v.row(FORMULA_BAR_KEY, ui.Box { w: .Fill, h: .Fixed { pt: FORMULA_BAR_HEIGHT_PT }, style: bar_st, align: .Center, gap: 0.0 }, |mut v| { ... })`):
    - **Border highlight:** Use `color_accent()` (crimson) border when `frame.formula_bar.editing` is `true`, and `color_border()` when viewing.
    - **Name Box** (left, `w: .Fixed { pt: FORMULA_NAME_BOX_WIDTH_PT }`, `h: .Fill`): decorative box showing `frame.formula_bar.addr` centered in semibold `color_text()` on `color_header()` background.
    - **`fx` Badge** (next, `w: .Fixed { pt: FORMULA_FX_WIDTH_PT }`, `h: .Fill`): decorative box showing `"fx"` centered (`color_accent()` when editing, `color_muted()` when viewing).
    - **Formula/Input Area** (fills remaining width):
      - When `frame.formula_bar.field` is `.Some(f)` (Insert mode): render Blood's live `v.field(f.key.clone(), f.label.clone(), f.value.clone(), field_spec(), |move next| AppMsg.EditorChanged { value: move next })`.
      - When `.None` (Normal / Visual / Command / Search / Help): render a decorative `v.text_box("formula-bar-text", display_text, .Fill, .Fill, text_st)` showing `frame.formula_bar.text` (left-aligned, `BODY_PT`, `color_text()`). If `frame.formula_bar.text` is empty, display `""` (blank, clean).
  - Note on menu dropdown z-order: `draw_menu_bar` renders its dropdown with `overlay: true` right after `menubar`, so it floats above `formula-bar` and `grid` cleanly without extra changes.

### 3. Tests (`tests/ui_native_test.blood`)
Add focused tests verifying:
1. `FrameView.formula_bar` in Normal mode shows the active cell's address (`"B2"`) and raw formula text (`"=B1*2"`), with `editing == false` and `field.is_none()`.
2. `FrameView.formula_bar` on an empty cell shows `text == ""` and on a number/text cell shows the raw edit text (`"10"`, `"Name"`).
3. `FrameView.formula_bar` in Visual mode shows the normalized range (e.g. `"A1:B2"`) in `addr`.
4. `FrameView.formula_bar` in Insert mode has `editing == true`, `field.is_some()`, `text == snapshot.editor_buffer`, and live-updates as characters are typed.
5. `viewport_for_window(WINDOW_WIDTH, WINDOW_HEIGHT)` accounts for `FORMULA_BAR_HEIGHT_PT` (verify expected row count drops appropriately vs the pre-formula-bar chrome height).
6. End-to-end native window step test: pressing `i` focuses `field_id(EDITOR_FIELD_KEY)` (now nested under `"formula-bar"`), typing `"=B1*3"` updates `state.ui.editor_buffer`, and pressing `Enter` commits the formula and returns focus to `ui.Id.none()`.

### 4. Hygiene
- Strictly NO mouse/pointer handlers anywhere.
- Strictly NO `"Excel"` naming anywhere.
- No calculation, formula parsing, or number formatting logic in `src/ui/native/`.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped)
- `blood.exe build cli.main -o hemo.exe` -> exit 0
- Append handoff entry to `HANDOFF_LOG.md`.
