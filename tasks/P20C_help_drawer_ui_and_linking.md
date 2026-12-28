# Task P20C: Concept B Multi-Column "Which-Key" Help Drawer & HTML Guide Link-Out

## Objective
1. Replace the unreadable, transparent 12-line `draw_help_overlay` with **Concept B: Multi-Column "Which-Key" Bottom Drawer** — an opaque, high-contrast panel docked cleanly above the sheet bar with a crimson top accent border, inline filter header, match counter, and 4 side-by-side category columns so 30–40+ shortcuts are readable at a glance with zero grid bleed-through.
2. Wire `effects.ExternalOpen` (Task `P20A`) and `:docs` / `pending_open_doc` (Task `P20B`) into the native shell so users can launch `shortcuts.html` or `functions.html` in their default browser via:
   - `Ctrl+O` (`shortcuts.html`) and `Ctrl+F` (`functions.html`) while the `?` Help drawer is open,
   - `Help` menu items (`Shortcuts Guide (HTML)` and `Functions Guide (HTML)`), or
   - `:docs [shortcuts|functions]` in Command mode.

## Prerequisites
- Tasks `P20A` and `P20B` completed and passing.

## Allowed Files
- `src/ui/native/view.blood`
- `src/ui/native/app.blood`
- `src/ui/native/menubar.blood`
- `src/cli/main.blood`
- `tests/ui_native_test.blood`
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/eval/`, `src/codec/`, `src/engine/`, `src/effects/`, `src/commands/`, or `src/ui/state/`.

## Requirements

### 1. View-Model Support (`src/ui/native/view.blood`)
- Extend `HelpOverlayView` with `pub total_entries: u64` (total unfiltered count from `hemo_ui.state.key_help_entries().len()`) so the drawer header can display `"N / 49"` live match counts.
- Keep `HELP_FIELD_KEY = "help-filter"` and `field.label = "Filter key reference"` **unchanged** (required by existing WinApp test `04_commands_menus_overlays.ps1`).

### 2. Concept B Multi-Column "Which-Key" Bottom Drawer (`src/ui/native/app.blood`)
Replace `draw_help_overlay` with an opaque docked drawer rendered cleanly above `draw_sheet_bar`:

- **Opaque container & zero bleed-through:**
  - Wrap the entire drawer in a solid `v.col("help-drawer", ui.Box { w: .Fill, h: .Hug, style: drawer_st, gap: 6.0 }, ...)` where `drawer_st` has:
    - `bg: .Some(color_surface())` (solid opaque `#17171a`-equivalent surface, never transparent)
    - `border_w: 1.0`, `border: .Some(color_border())`
    - `pad: ui.Insets.xy(12.0, 8.0)`
  - Add a crisp `2.0pt` crimson top accent bar (`bg: .Some(color_accent())`, `h: .Fixed { pt: 2.0 }`, `w: .Fill`) at the very top of the drawer (just like the active cell/sheet tab identity) so the drawer clearly separates from the grid above it.
  - Ensure the grid above the drawer does NOT paint over or bleed behind the drawer (if `draw_grid_cells` currently overflows its available height when the drawer is open, either clamp/reduce visible grid rows while `frame.help.is_some()` or render the drawer with `overlay: true` / solid backdrop anchored at the bottom above the sheet bar — verify in layout math that zero row numbers or gridlines overlap the drawer!).
- **Header strip (`v.row`):**
  - Left: `"Key reference"` title (**exact string `"Key reference"`** required by `tests/ui_native_test.blood` and `04_commands_menus_overlays.ps1`!), `HEADER_PT`, `ui.FACE_SEMIBOLD`, `color_text()`.
  - Middle: inline `v.field` for `help.field` (`"Filter key reference"`), fixed reasonable width (e.g., `240.0pt`–`300.0pt`), plus live match count badge (e.g., `"49 / 49"` or `"6 / 49"`, muted text).
  - Right (`v.spacer` + decorative text): `"Ctrl+O: shortcuts.html  ·  Ctrl+F: functions.html  ·  Esc: Close"` in `HELP_ENTRY_PT` muted/accented text.
- **4-Column Category Body (`v.row` of `v.col`s):**
  - Group `help.entries` via `hemo_ui.state.help_entries_for_category(help.entries, cat)` across the 4 categories in order:
    1. `.Navigation` (`"NAVIGATION"`)
    2. `.Editing` (`"EDITING & VISUAL"`)
    3. `.SheetsView` (`"SHEETS & VIEW"`)
    4. `.Commands` (`"COMMANDS & MODES"`)
  - Only render categories that have `> 0` matching entries (so typing a filter collapses irrelevant columns cleanly!). If 0 entries match across all categories, show a single clear empty-state line: `"No matching shortcuts — press Backspace to clear or Ctrl+O to open shortcuts.html"`.
  - Each column is a `v.col` with `w: .Fill`, `gap: 2.0`:
    - Category header in `HELP_ENTRY_PT`, `ui.FACE_SEMIBOLD`, crimson/accent or bright text (`color_accent()` or `color_text()`).
    - Each entry is a `v.row` with `gap: 6.0`, `h: .Fixed { pt: 17.0 }`:
      - Key column: `e.keys` in `HELP_ENTRY_PT`, `ui.FACE_SEMIBOLD`, `color_text()` (with subtle `color_bg()` pill/box or fixed key column width ~`115.0pt` so descriptions align cleanly).
      - Description column: `e.description` in `HELP_ENTRY_PT`, `ui.FACE_REGULAR`, `color_muted()`, `w: .Fill`.
  - Per-column cap: `HELP_MAX_ROWS_PER_COL: u64 = 16u64` (high enough that all ~10–15 entries per column display without truncation; if a column ever exceeds it, show `"+N more (filter)"` at the bottom of that column).

### 3. HTML Link-Out Wiring (`src/ui/native/app.blood`, `src/ui/native/menubar.blood`, `src/cli/main.blood`)
- **Capability plumbing:**
  - Add `effects.ExternalOpen` to `on(...)`, `run_native(...)` (`needs { ui.WindowHost, effects.FileSystem, effects.FileDialog, effects.ExternalOpen }`), and `src/cli/main.blood` `main()` (defaulting to `RealExternalOpen`).
- **Pure path resolution + effect helper in `src/ui/native/app.blood`:**
  - Add `pub fn open_help_doc(mut state: AppState, filename: str) needs { effects.FileSystem, effects.ExternalOpen }`:
    - Build candidate paths via `effects.help_doc_candidates(filename, exe_dir_hint)` (use current exe directory if available from host/args, or `.None` fallback to CWD + `filename`).
    - Pick the first candidate where `effects.fs_exists(cand)` is `true` (via `effects.FileSystem`).
    - If none exists: set `state.ui.status_message = "Could not find " + filename`, `state.ui.status_level = .Error`, and return without calling `effects.open_path`.
    - Otherwise call `effects.open_path(found)`:
      - `.Ok(())` -> `state.ui.status_message = "Opened " + filename + " in browser"`, `state.ui.status_level = .Info`.
      - `.Err(d)` -> `state.ui.status_message = d.message`, `state.ui.status_level = .Error`.
- **Keyboard shortcuts inside Help drawer (`bind_help_keys` & `on`):**
  - In `bind_help_keys(mut v)`: bind `Ctrl+O` (`bind_char(mut v, 'o', primary, true, false, false)`) and `Ctrl+F` (`bind_char(mut v, 'f', primary, true, false, false)`).
  - In `on(...)` when `state.ui.help_open && ctrl && !shift && !alt`:
    - `'o'` / `'O'` -> call `open_help_doc(mut state, "shortcuts.html")` and mark handled.
    - `'f'` / `'F'` -> call `open_help_doc(mut state, "functions.html")` and mark handled.
- **Consume `pending_open_doc` after any command / menu activation:**
  - After dispatching a key or menu activation in `on(...)`, check `match hemo_ui.state.take_pending_open_doc(mut state.ui)`:
    - `.Some(filename)` -> call `open_help_doc(mut state, filename)`.
    - `.None` -> no-op.
- **Help Menu (`src/ui/native/menubar.blood`):**
  - Update `menu_item_count(.Help)` from `2u64` to `4u64`:
    - `0 => "Key Reference"`
    - `1 => "Command Help"`
    - `2 => "Shortcuts Guide (HTML)"` -> `menu_run(mut ui, "docs shortcuts")`
    - `3 => "Functions Guide (HTML)"` -> `menu_run(mut ui, "docs functions")`

### 4. Tests (`tests/ui_native_test.blood`)
- Update any existing `on(...)` test wrappers to provide `effects.MockExternalOpen` (alongside `MockFileSystem` and `MockFileDialog`).
- Add tests verifying:
  1. Opening `?` renders `"Key reference"`, `"Filter key reference"`, all 4 category titles (`"NAVIGATION"`, `"EDITING & VISUAL"`, `"SHEETS & VIEW"`, `"COMMANDS & MODES"`), and the `"Ctrl+O"` hint.
  2. Filtering with `"gg"` hides empty categories while keeping `"NAVIGATION"` visible.
  3. Pressing `Ctrl+O` in Help mode with `"shortcuts.html"` seeded in `MockFileSystem` invokes `MockExternalOpen` with `"shortcuts.html"` and sets `.Info` status `"Opened shortcuts.html in browser"`.
  4. Pressing `Ctrl+F` in Help mode with `"functions.html"` seeded invokes `MockExternalOpen` with `"functions.html"`.
  5. Pressing `Ctrl+O` when `"shortcuts.html"` does NOT exist in `MockFileSystem` sets `.Error` status (`"Could not find shortcuts.html"`) and makes 0 calls to `MockExternalOpen`.
  6. Running `:docs shortcuts` or activating Help menu index 2 / 3 invokes `MockExternalOpen` via `pending_open_doc`.
- Confirm existing test `"Key reference"` assertions in `tests/ui_native_test.blood` remain green.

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
