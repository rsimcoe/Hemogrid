# Task P9E: Multi-Sheet UI State, Sheet Tab Bar, `gt`/`gT` Shortcuts, Menu & WinApp E2E

## Objective
Wire multi-sheet navigation, sheet tabs, Vim-native `gt`/`gT` shortcuts, and top menu bar sheet actions into the windowless UI state machine (`src/ui/state/`) and native Blood UI shell (`src/ui/native/`), and add an automated Windows UI E2E test (`tests/winapp/05_multi_sheet.ps1`).

## Prerequisites
- Task `P9D` completed.

## Allowed Files
- `src/ui/state/state.blood`
- `src/ui/native/view.blood`
- `src/ui/native/app.blood`
- `src/ui/native/menubar.blood`
- `tests/ui_state_test.blood`
- `tests/ui_native_test.blood`
- `tests/winapp/HemogridWinApp.psm1` (add optional `-Sheet` parameter to `Read-HemoRange` and `Assert-HemoCell` only)
- `tests/winapp/05_multi_sheet.ps1`
- `README.md`
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/eval/`, `src/codec/`, `src/engine/`, `src/commands/`, or `src/cli/`.

## Requirements

### 1. Windowless UI State (`src/ui/state/state.blood`)
- **Snapshot data:**
  - Add `@derive(Eq) pub struct SheetTabSnapshot { pub id: model.SheetId, pub name: str, pub active: bool }`.
  - Add `pub sheets: Vec<SheetTabSnapshot>` and `pub active_sheet_name: str` to `ViewportSnapshot`.
- **Per-sheet view preservation:**
  - Track per-sheet `(active: CellAddr, viewport_origin: CellAddr)` in a `Map<model.SheetId, SheetCursorState>` inside `UiState`.
  - When `apply_command_result` sees `result.hints.sheet_changed == true`:
    - Save prior sheet's cursor/viewport (if that sheet still exists), restore target sheet's saved cursor/viewport (or default to `A1` for new/unvisited sheets), clear Visual selection (`selection_anchor = .None`, return to Normal mode if in Visual), and sync `state.session.active`.
  - On file reload (`:e` / `:e!`), clear the per-sheet cursor map and reset to `A1`.
- **Keyboard shortcuts (Normal mode, strictly keyboard-only):**
  - Extend existing `pending_g` prefix:
    - `g` then `g` -> top of sheet (`A1`, existing behavior)
    - `g` then `t` -> `UiAction.ExecuteCommand { line: "sheet-next" }`
    - `g` then `T` -> `UiAction.ExecuteCommand { line: "sheet-prev" }`
- **Command completion & Help overlay:**
  - Use `commands.complete_with_session` for Command-mode `Tab` completion so `:sheet ` completes actual sheet names.
  - Add `?` help overlay entries for `gt`, `gT`, `:sheet [name|index]`, `:sheet-new [name]`, `:sheet-rename <name>`, `:sheet-delete [name]`.
- **Status line:**
  - Show active sheet name cleanly in the status line alongside mode and active cell (e.g., `[NORMAL] Sheet1!A1 ...`).

### 2. Native Presentation Shell (`src/ui/native/`)
- **View model (`src/ui/native/view.blood`):**
  - Expose `pub sheets: Vec<hemo_ui.state.SheetTabSnapshot>` and `pub active_sheet_name: str` on `FrameView` (copied directly from `ViewportSnapshot`).
- **Sheet Tab Bar (`src/ui/native/app.blood`):**
  - Add `pub const SHEET_BAR_HEIGHT_PT: f32 = 24.0`.
  - Subtract `SHEET_BAR_HEIGHT_PT` in `viewport_for_window` so grid rows never clip behind the tab bar.
  - Render a compact, **strictly keyboard-only** (decorative nodes only — NO mouse/click handlers) Sheet Tab Bar directly above the bottom status bar:
    - Each sheet rendered as a tab box (`Sheet1`, `Budget`, ...); the active sheet tab uses `color_header_active_bg()`, bright `color_text()`, and a `2.0pt` crimson `color_accent()` border; inactive tabs use `color_surface()`, `color_muted()`, and `1.0pt` `color_border()`.
    - Right-aligned muted hint: `gt / gT  |  :sheet-new`.
- **Top Menu Bar (`src/ui/native/menubar.blood`):**
  - Append sheet actions to the end of the `View` (or `File`) menu — **do NOT shift the index of existing menu items** so existing P8 WinApp tests (`04_commands_menus_overlays.ps1`) continue passing without regressions. Every item routes strictly through `execute_command_line` or Command-bar prefill:
    - `New Sheet` -> executes `"sheet-new"`
    - `Next Sheet (gt)` -> executes `"sheet-next"`
    - `Prev Sheet (gT)` -> executes `"sheet-prev"`
    - `Rename Sheet...` -> prefills Command bar with `"sheet-rename "`
    - `Delete Sheet` -> executes `"sheet-delete"`
- **Accessibility:**
  - Include the active sheet name in the grid's accessible value string (e.g., `Sheet1!A1`).

### 3. WinApp CLI Harness Update & Automated UI Test (`tests/winapp/`)
- **Harness (`tests/winapp/HemogridWinApp.psm1`):**
  - Add optional `[string]$Sheet` parameter to `Read-HemoRange` and `Assert-HemoCell` (when provided, passes `'--sheet', $Sheet` to `hemo.exe read`). Keep existing single-sheet calls 100% backward compatible.
- **Multi-Sheet E2E Test (`tests/winapp/05_multi_sheet.ps1`):**
  - Auto-discovered by `tests/winapp/run_winapp_tests.ps1`. Using `HemogridWinApp.psm1` (keyboard-only, `try { ... } finally { Stop-HemoSession ... }`):
    1. Launch `hemo.exe ui` on a clean temp `.hemo` workbook.
    2. Enter `100` in `Sheet1!A1` and `250` in `Sheet1!A2`.
    3. Run `:sheet-new Summary` -> enter `=SUM(Sheet1!A1:A2)` in `Summary!A1`.
    4. Press `gT` to switch back to `Sheet1`, verify `Sheet1` is active by editing `Sheet1!A1` to `150`.
    5. Press `gt` to switch to `Summary`, rename via `:sheet-rename Totals`, save (`:w`), quit (`:q`).
    6. Verify via `hemo.exe check` (`sheets == 2`, `sheet_names == ["Sheet1", "Totals"]`) and `Assert-HemoCell -Sheet 'Totals' -Addr 'A1' -Value 400` (proving both multi-sheet UI and cross-sheet live recalculation!).

### 4. Documentation (`README.md`)
- Document multi-sheet commands (`:sheet`, `:sheet-new`, `:sheet-rename`, `:sheet-delete`, `:sheet-next`, `:sheet-prev`), `gt`/`gT` shortcuts, cross-sheet formula syntax (`Sheet2!A1`, `'Q1 Budget'!A1:B5`), and CLI `--sheet` flag. Remove the single-sheet limitation bullet.

### 5. Hygiene
- Strictly NO mouse/pointer handlers anywhere.
- Strictly NO `"Excel"` naming anywhere.
- No calculation/formatting logic in `src/ui/`.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped)
- `blood.exe build cli.main -o hemo.exe` -> exit 0
- `powershell -ExecutionPolicy Bypass -File tests/winapp/run_winapp_tests.ps1 -Filter 05_multi_sheet` -> passes with 0 failures and 0 orphan `hemo.exe` processes.
- Full P8 + P9 WinApp regression run: `powershell -ExecutionPolicy Bypass -File tests/winapp/run_winapp_tests.ps1` -> all tests (`01_smoke` through `05_multi_sheet`) pass with 0 failures and 0 orphans.
- Append handoff entry to `HANDOFF_LOG.md`.
