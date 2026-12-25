# Task P12B: Inline Opaque Command & Search Bar (Fix Row-Overlap & Inline Prompt)

## Objective
Fix the unreadable Command and Search bar presentation where the `"Command"` / `"Selection target: ..."` title currently renders with a transparent background above the input box (overlapping the bottom grid row header, e.g. `Con42and`) and the input line itself shows only raw buffer text (`w|`) without a `:` prefix or context label.

Refactor `draw_command_bar` and `draw_search_bar` to follow the same clean, opaque single-row badge + live-field architecture used by `draw_formula_bar` (Task P11A), so the label and prompt prefix (`:` / `/`) are rendered **inside the text line** with solid backgrounds and crisp borders.

## Prerequisites
- Existing build and tests pass (`blood.exe check`, `blood.exe lint`, `blood.exe test`).
- Can run in parallel with `P12C`. If `P12A` is running concurrently, coordinate merges on `src/ui/native/app.blood` (P12A only touches `draw_grid_cells`; P12B only touches layout constants, `field_id`, `draw_command_bar`, and `draw_search_bar`).

## Allowed Files
- `src/ui/native/app.blood`
- `tests/ui_native_test.blood`
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/eval/`, `src/codec/`, `src/engine/`, `src/commands/`, `src/cli/`, `src/ui/state/`, or `src/ui/native/view.blood`.

## Requirements

### 1. Layout Constants & Focus ID Wiring (`src/ui/native/app.blood`)
- Add container keys and badge width constants alongside `FORMULA_BAR_KEY`:
  ```blood
  pub const COMMAND_BAR_KEY: str = "command-bar-row"
  pub const SEARCH_BAR_KEY: str = "search-bar-row"
  pub const COMMAND_BADGE_MIN_WIDTH_PT: f32 = 88.0
  pub const COMMAND_PREFIX_WIDTH_PT: f32 = 24.0
  pub const CANDIDATES_HEIGHT_PT: f32 = 22.0
  ```
- **CRITICAL — Update `field_id(key: str) -> ui.Id`:**
  Because `COMMAND_FIELD_KEY` (`"command-bar"`) and `SEARCH_FIELD_KEY` (`"search-bar"`) will now live inside `COMMAND_BAR_KEY` and `SEARCH_BAR_KEY` rows instead of directly under `"root"`, update `field_id`:
  ```blood
  pub fn field_id(key: str) -> ui.Id {
      if key == EDITOR_FIELD_KEY {
          ui.key("root").child(FORMULA_BAR_KEY).child(key)
      } else if key == COMMAND_FIELD_KEY {
          ui.key("root").child(COMMAND_BAR_KEY).child(key)
      } else if key == SEARCH_FIELD_KEY {
          ui.key("root").child(SEARCH_BAR_KEY).child(key)
      } else {
          ui.key("root").child(key)
      }
  }
  ```
  Verify `HELP_FIELD_KEY` stays directly under `"root"`.

### 2. Opaque Inline Command Bar (`draw_command_bar` in `src/ui/native/app.blood`)
- Replace the stacked transparent `v.text_box("command-title", ...)` + bare `v.field(...)` with a single opaque horizontal row:
  - Outer row: `v.row(COMMAND_BAR_KEY, ui.Box { w: .Fill, h: .Fixed { pt: FIELD_HEIGHT_PT }, style: bar_st, align: .Center, gap: 0.0 }, |mut v| { ... })`
    - `bar_st`: `bg: .Some(color_surface())`, `border_w: 1.5`, `border: .Some(color_accent())`.
  - **Left Context Badge** (`"command-badge-box"`):
    - Text: when `cmd.target_text` is `.Some(t)` -> `"Target " + t` (e.g. `"Target A1:C3"`); otherwise -> `"Command"`.
    - Width: computed cleanly from text length (`let w = badge_text.len().to_f32() * 7.5 + 18.0`, clamped to at least `COMMAND_BADGE_MIN_WIDTH_PT`).
    - Style: opaque `color_header()` background, `1.0pt` `color_border()`, centered semibold `HEADER_PT` `color_text()`. Decorative node (`v.decorative()`).
  - **Prompt Prefix Badge** (`"command-prefix-box"`):
    - Fixed width `COMMAND_PREFIX_WIDTH_PT`, `h: .Fill`.
    - Displays `":"` centered in semibold `HEADER_PT` crimson `color_accent()` on `color_surface()` with `1.0pt` `color_border()`. Decorative node (`v.decorative()`).
  - **Live Text Field** (fills remaining width):
    - `v.field(cmd.field.key.clone(), cmd.field.label.clone(), cmd.field.value.clone(), field_spec(), |move next| AppMsg.CommandChanged { value: move next })`.
- **Completion Candidates Row (when `cmd.candidates.len() > 0`):**
  - Render inside an **opaque** `v.row("command-candidates-row", ui.Box { w: .Fill, h: .Fixed { pt: CANDIDATES_HEIGHT_PT }, style: cand_box_st, align: .Center }, ...)` with `bg: .Some(color_surface())`, `border_w: 1.0`, `border: .Some(color_border())` so completion text never bleeds over the grid.
- Note: Do NOT render any transparent floating text above `COMMAND_BAR_KEY`.

### 3. Opaque Inline Search Bar (`draw_search_bar` in `src/ui/native/app.blood`)
- Apply the exact same single-row opaque layout to `draw_search_bar`:
  - Outer row: `v.row(SEARCH_BAR_KEY, ui.Box { w: .Fill, h: .Fixed { pt: FIELD_HEIGHT_PT }, style: bar_st, align: .Center, gap: 0.0 }, |mut v| { ... })` with opaque `color_surface()` bg and `1.5pt` `color_accent()` border.
  - **Left Context Badge** (`"search-badge-box"`): `"Search"` (opaque `color_header()`, centered semibold `color_text()`).
  - **Prompt Prefix Badge** (`"search-prefix-box"`): `"/"` (fixed `COMMAND_PREFIX_WIDTH_PT`, crimson `color_accent()`).
  - **Live Text Field**: `v.field(sr.field.key.clone(), sr.field.label.clone(), sr.field.value.clone(), field_spec(), |move next| AppMsg.SearchChanged { value: move next })`.
  - **Right Match Counter Badge** (`"search-count-box"`): opaque muted text showing `"<preview_count> matches"` (and `" @ <addr>"` when `sr.current` is `.Some(c)`), right-aligned inside the same row!

### 4. Tests (`tests/ui_native_test.blood`)
Add/update focused tests verifying:
1. `field_id(COMMAND_FIELD_KEY) == ui.key("root").child(COMMAND_BAR_KEY).child(COMMAND_FIELD_KEY)` and `field_id(SEARCH_FIELD_KEY) == ui.key("root").child(SEARCH_BAR_KEY).child(SEARCH_FIELD_KEY)`.
2. End-to-end `ui.Scene` step test for Command mode: pressing `:` (or activating `File -> Save As` from the menu) focuses `field_id(COMMAND_FIELD_KEY)`, typing `"sheet-new Summary"` updates `state.ui.command_buffer`, and pressing `Enter` executes the command and returns focus to `ui.Id.none()`.
3. End-to-end `ui.Scene` step test for Search mode: pressing `/` focuses `field_id(SEARCH_FIELD_KEY)`, typing a query updates `search_buffer`, and pressing `Enter` / `Escape` returns focus to `ui.Id.none()`.

### 5. Hygiene
- Strictly NO mouse/pointer handlers anywhere.
- Strictly NO `"Excel"` naming anywhere.
- No calculation, formula parsing, or number formatting logic in `src/ui/native/`.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped)
- `blood.exe build cli.main -o hemo.exe` -> exit 0
- Append handoff entry to `HANDOFF_LOG.md`.
