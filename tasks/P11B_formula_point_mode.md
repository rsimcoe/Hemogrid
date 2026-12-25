# Task P11B: Keyboard Formula Cell & Range Picking (Point Mode)

## Objective
Enable keyboard-only cell and rectangular range selection while typing a formula in Insert mode ("Point Mode"), so users never have to manually type A1 cell addresses or ranges like `A1:A5` or `$A$1:$A$5`.

When editing a formula (buffer starts with `=`) at a reference-expecting position (e.g. after `=`, `(`, `,`, `+`, `-`, `*`, `/`, `&`, `<`, `>`, `:`), pressing arrow keys moves a live reference picker across the grid, `Shift+Arrows` extends a range, `F4` cycles absolute `$` markers, and typing any operator/character (such as `)`, `,`, `+`) seamlessly accepts the reference and resumes formula entry.

## Prerequisites
- Task `P11A` completed (top Formula Bar in place).

## Allowed Files
- `src/ui/state/state.blood`
- `src/ui/native/view.blood`
- `src/ui/native/app.blood`
- `tests/ui_state_test.blood`
- `tests/ui_native_test.blood`
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/eval/`, `src/codec/`, `src/engine/`, `src/commands/`, `src/cli/`, or existing golden snapshot `.txt` files.

## Requirements

### 1. Windowless UI State Machine (`src/ui/state/state.blood`)

#### A. Key Codes & State Data
- Add `F2` and `F4` variants to `pub enum KeyCode`.
- Add a plain, data-only struct for active formula pointing:
  ```blood
  @derive(Copy, Eq)
  pub struct FormulaPointState {
      pub anchor: model.CellAddr
      pub cursor: model.CellAddr
      pub span_start: u64
      pub span_end: u64
      pub abs_mode: u8   // 0 = A1, 1 = $A$1, 2 = A$1, 3 = $A1
  }
  ```
- Add `pub formula_point: Option<FormulaPointState>` to `UiState` (initialized to `.None`).
- Add fields to `ViewportSnapshot`:
  - `pub formula_ref_range: Option<model.Range>` — `.Some(model.Range.normalize(fp.anchor, fp.cursor))` when `formula_point` is `.Some(fp)`, else `.None`.
  - `pub formula_can_point: bool` — `true` when `mode == .Insert` and (`formula_point.is_some()` or `can_start_formula_point(editor_buffer, editor_cursor)`).
- **Golden snapshot compatibility:** Do NOT change the existing output format of `ViewportSnapshot.render_text()` when `formula_ref_range` is `.None` (only append a `formula_ref: <range>` line if `formula_ref_range` is `.Some(...)`, OR keep `render_text()` unchanged when `.None`) so all 6 existing `tests/golden/*.txt` files pass unchanged!
- **Status line:** When `formula_point` is `.Some(fp)`, include ` ref=<range>` in `build_status_line` (e.g. `[INSERT] Sheet1!C1 ref=A1:A3 edit="=SUM(A1:A3"`). When `formula_point` is `.None`, `build_status_line` output MUST remain byte-for-byte identical to before.

#### B. Reference-Expecting Position Detection (Pure Helper)
- Add `pub fn can_start_formula_point(buf: str, cursor: u64) -> bool`:
  1. Must have `buf.len() > 0` and `buf.byte(0) == '='` and `cursor > 0` and `cursor <= buf.len()`.
  2. Scan `buf[0..cursor]` to check string-literal parity (count `"` bytes). If inside an unclosed `"..."` string literal (odd number of `"`), return `false`.
  3. Walk backwards from `cursor` skipping ASCII spaces (`' '`) and tabs (`'\t'`). If nothing precedes the cursor, return `false`.
  4. Let `b` be that preceding byte. Return `true` iff `b` is one of:
     `'='`, `'('`, `','`, `'+'`, `'-'`, `'*'`, `'/'`, `'&'`, `'<'`, `'>'`, `':'`, `'^'`.
  5. Otherwise return `false`.

#### C. Formatting Picked References (Reuse `model.format_cell_ref`)
- Never hand-roll A1 formatting — use `model.format_cell_ref(model.CellRef { col, row, abs_col, abs_row })`:
  - `abs_mode == 0`: `abs_col = false, abs_row = false` (`A1`)
  - `abs_mode == 1`: `abs_col = true, abs_row = true` (`$A$1`)
  - `abs_mode == 2`: `abs_col = false, abs_row = true` (`A$1`)
  - `abs_mode == 3`: `abs_col = true, abs_row = false` (`$A1`)
- If `anchor == cursor`, format as single cell (`A1` / `$A$1` / etc.).
- If `anchor != cursor`, normalize `let rng = model.Range.normalize(anchor, cursor)` and format as `<start_ref>:<end_ref>` (e.g. `A1:A5`, `$A$1:$A$5`).

#### D. Viewport Helper
- Extract `priv fn ensure_addr_visible(mut state: UiState, target: model.CellAddr)` (which `ensure_visible` calls with `state.active`).
- While pointing, call `ensure_addr_visible(mut state, fp.cursor)` so the grid viewport scrolls smoothly to follow the picked cell.
- When exiting Point mode (typing a character, pressing `F2`, committing, or cancelling), call `ensure_visible(mut state)` so the viewport returns to `state.active`.

#### E. Insert-Mode Pointing Transitions (`handle_insert_key`)
Add a public helper `pub fn clear_formula_point(mut state: UiState)` (sets `state.formula_point = .None` and calls `ensure_visible(mut state)`) so `app.blood` can call it when the native text field emits `EditorChanged`.

Inside `handle_insert_key(mut state: UiState, key: KeyEvent) -> UiAction`:
1. **`Ctrl+c`:** Clear `formula_point`, call `cancel_insert(mut state)`, call `ensure_visible(mut state)`, return `.Redraw`.
2. **`Enter` / `Shift+Enter` / `Tab` / `Shift+Tab` / `Esc`:** Clear `formula_point`, call `commit_insert_edit(mut state)` (and apply the normal `Enter`/`Tab` move), call `ensure_visible(mut state)`, return `.Redraw`.
3. **`F2` (manual Point mode toggle):**
   - If `state.formula_point.is_some()`: clear `formula_point`, call `ensure_visible(mut state)`, return `.Redraw`.
   - Else if `can_start_formula_point(state.editor_buffer, state.editor_cursor)`: start Point mode with `anchor = state.active`, `cursor = state.active`, `abs_mode = 0`, insert the formatted ref at `state.editor_cursor`, update `span_start`/`span_end`/`editor_cursor`, return `.Redraw`.
   - Else: `.None`.
4. **`F4` (cycle `$` absolute markers):**
   - Only when `state.formula_point` is `.Some(fp)`:
     - Increment `fp.abs_mode = (fp.abs_mode + 1u8) % 4u8`.
     - Replace `state.editor_buffer[fp.span_start..fp.span_end]` with the newly formatted reference, update `fp.span_end` and `state.editor_cursor = fp.span_end`, store updated `fp`, return `.Redraw`.
   - Otherwise `.None`.
5. **Arrow keys (`Left`, `Right`, `Up`, `Down`) and `PageUp`, `PageDown` (plain or with `Shift`, no `Ctrl`/`Alt`):**
   - Compute `(dcol, drow)` (`Left: (-1,0)`, `Right: (1,0)`, `Up: (0,-1)`, `Down: (0,1)`, `PageUp: (0, -viewport_rows)`, `PageDown: (0, +viewport_rows)`).
   - **Case 1: `state.formula_point` is `.Some(fp)` (already pointing):**
     - `next_cursor = clamp_move(fp.cursor, dcol, drow)` (using `clamp_col` / `clamp_row`).
     - If `key.shift`: keep `fp.anchor` unchanged, set `fp.cursor = next_cursor`.
     - Else: set `fp.anchor = next_cursor`, `fp.cursor = next_cursor`.
     - Rewrite `state.editor_buffer[fp.span_start..fp.span_end]` with the newly formatted ref, update `fp.span_end` and `state.editor_cursor = fp.span_end`, call `ensure_addr_visible(mut state, fp.cursor)`, return `.Redraw`.
   - **Case 2: `state.formula_point` is `.None` AND `can_start_formula_point(state.editor_buffer, state.editor_cursor)` is `true`:**
     - `next_cursor = clamp_move(state.active, dcol, drow)`.
     - `anchor = if key.shift { state.active } else { next_cursor }`.
     - `span_start = state.editor_cursor`.
     - Insert formatted ref at `span_start`, set `span_end = span_start + ref_text.len()`, `state.editor_cursor = span_end`, `state.formula_point = .Some(FormulaPointState { anchor, cursor: next_cursor, span_start, span_end, abs_mode: 0u8 })`, call `ensure_addr_visible(mut state, next_cursor)`, return `.Redraw`.
   - **Case 3: Not pointing and NOT at a ref-expecting position:**
     - Preserve existing behavior (`Left`/`Right` move `editor_cursor`, `Up`/`Down`/`PageUp`/`PageDown` return `.None`).
6. **Any other editing key (`Char`, `Backspace`, `Delete`, `Home`, `End`):**
   - If `state.formula_point.is_some()`: call `clear_formula_point(mut state)` first, then process the key normally in Insert mode! (So typing `)` or `+` or `,` immediately accepts the picked reference and appends the typed character.)
7. **Help overlay (`key_help_entries`):**
   - Add concise entries:
     - `"Insert (=): Arrows / Shift+Arrows"` -> `"Pick cell / extend range in formula"`
     - `"Insert (=): F4"` -> `"Cycle $ absolute markers while picking"`
     - `"Insert (=): F2"` -> `"Toggle formula cell-picking mode"`

### 2. Native Presentation Shell (`src/ui/native/view.blood` & `src/ui/native/app.blood`)

#### A. View Model (`src/ui/native/view.blood`)
- Add to `FrameView`:
  - `pub formula_pointing: bool` (`snapshot.formula_ref_range.is_some()`)
  - `pub formula_can_point: bool` (`snapshot.formula_can_point`)
  - `pub formula_ref_range: Option<model.Range>` (`snapshot.formula_ref_range`)
- Add `pub pointing: bool` to `FormulaBarView` (`snapshot.formula_ref_range.is_some()`).

#### B. Key Bindings & Event Routing (`src/ui/native/app.blood`)
- Add `F2` and `F4` to `pub enum HostKey`, `key_in` (`ui.KeyIn.F { n: 2u8 }`, `ui.KeyIn.F { n: 4u8 }`), and `key_code` (`.F2`, `.F4`).
- Update `bind_insert_keys(frame: FrameView, mut v: ui.View<AppMsg>)`:
  - Always bind: `Enter`, `Shift+Enter`, `Tab`, `Shift+Tab`, `Escape`, `Ctrl+c`, `F2`, `F4`.
  - When `frame.formula_pointing || frame.formula_can_point`:
    - Bind `Left`, `Right`, `Up`, `Down`, `PageUp`, `PageDown` with both `mods_none()` (`shift: false`) and `mods_shift()` (`shift: true`)!
  - **Why this works cleanly in Blood UI:** In Blood's `ui` engine (`step.blood`), `v.key(...)` bindings take priority over the focused `TextField`, while unbound keys (ordinary typing like `)`, `+`, `,`, digits, letters, `Backspace`) fall straight through to `v.field` and emit `AppMsg.EditorChanged`.
- Update `apply_editor_change(mut state: AppState, move value: str)`:
  - When `state.ui.formula_point.is_some()`, call `hemo_ui.state.clear_formula_point(mut state.ui)` before updating `editor_buffer` and `editor_cursor`. This ensures typing `)` or `+` into `v.field` immediately exits Point mode while keeping the picked reference intact.

#### C. Visual Highlighting (`src/ui/native/app.blood`)
- Add distinct formula-pick colors (clearly distinguishable from crimson active-cell `color_accent()` and violet Visual selection `color_selection_edge()`):
  ```blood
  priv fn color_formula_pick_bg() -> ui.Color { ui.Color.from_rgb(0x102a33u32, 1.0) }
  priv fn color_formula_pick_edge() -> ui.Color { ui.Color.from_rgb(0x06b6d4u32, 1.0) }
  ```
- In `draw_grid_cells`:
  - Check `is_formula_ref`: `frame.formula_ref_range` contains `addr`.
  - Pass `is_formula_ref` into `cell_box_style_id`:
    - When `is_formula_ref` is `true` (and not the edit cell `is_active`, or if pointing at the edit cell itself use `color_formula_pick_edge()`), draw a `2.0pt` `color_formula_pick_edge()` border and `color_formula_pick_bg()` tint (preserving explicit cell `fill` if set).
- In `draw_formula_bar`:
  - When `frame.formula_bar.pointing` is `true`, highlight the formula bar border and `fx` badge with `color_formula_pick_edge()` (cyan) so Point mode is immediately visible.

### 3. Tests (`tests/ui_state_test.blood` & `tests/ui_native_test.blood`)
- **State tests (`tests/ui_state_test.blood`):**
  1. `can_start_formula_point` unit tests: `=` (true), `=SUM(` (true), `=A1+` (true), `=SUM(A1, ` (true), `=SUM(A1` (false), `="hello+` (false — inside string), `hello=` (false — not a formula).
  2. Single-cell picking: in `C1`, enter Insert, type `=`, press `Left` -> buffer `"=B1"`, press `Left` -> `"=A1"`, type `+`, press `Left` -> `"=A1+B1"`, press `Enter` -> commits `=A1+B1` and evaluates to `A1+B1`.
  3. Range picking with `Shift+Arrow`: in `C1`, type `=SUM(`, press `Left`, `Left` (`A1`), press `Shift+Down`, `Shift+Down` (`A1:A3`), type `)`, press `Enter` -> commits `=SUM(A1:A3)`.
  4. `F4` absolute marker cycling: `A1` -> `$A$1` -> `A$1` -> `$A1` -> `A1`, and range `A1:A3` -> `$A$1:$A$3` -> `A$1:A$3` -> `$A1:$A3` -> `A1:A3`.
  5. `F2` toggles Point mode off (preserving inserted ref) and allows `Left`/`Right` text cursor editing.
  6. `Ctrl+c` during Point mode discards the edit, clears `formula_point`, and restores viewport to `state.active`.
  7. Plain text (not starting with `=`): arrow keys never trigger Point mode.
  8. Mid-formula pointing: with `=SUM()+1` and cursor at index 5 (between `(` and `)`), pressing `Left` inserts `B1` cleanly -> `"=SUM(B1)+1"`.
  9. All existing golden tests pass without modification.
- **Native tests (`tests/ui_native_test.blood`):**
  1. Verify `FrameView.formula_pointing`, `formula_can_point`, and `formula_ref_range` update across Insert typing -> Arrow pick -> `Shift+Arrow` range -> typing `)` -> `Enter` commit.
  2. Verify through the native `ui.Scene` step loop (`app_step`) that typing `=SUM(` in `v.field`, sending `Left` + `Shift+Down` + `F4`, typing `)` into `v.field`, and pressing `Enter` commits `=SUM($B$1:$B$2)` and evaluates accurately!

### 4. Hygiene
- Strictly NO mouse/pointer handlers anywhere.
- Strictly NO `"Excel"` naming anywhere.
- Pure state machine in `src/ui/state/state.blood`; no calculation/formatting duplication in `src/ui/`.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped)
- `blood.exe build cli.main -o hemo.exe` -> exit 0
- Append handoff entry to `HANDOFF_LOG.md`.
