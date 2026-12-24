# Task P8D: WinApp CLI Automated Tests — Command Bar, Top Menu Bar, Search, Help & External Changes

## Objective
Implement `tests/winapp/04_commands_menus_overlays.ps1` using `HemogridWinApp.psm1` (from P8A) to verify the `:` command bar, Tab completion, keyboard-only top menu bar, `/` search mode, `?` help overlay, external disk-change conflict handling, and document the WinApp CLI test workflow in `README.md`.

## Prerequisites
- Task P8A completed (`tests/winapp/HemogridWinApp.psm1` and `tests/winapp/run_winapp_tests.ps1` exist and pass).

## Allowed Files
- `tests/winapp/04_commands_menus_overlays.ps1`
- `README.md` (add concise WinApp CLI automated UI testing section only)
- `HANDOFF_LOG.md`

Do NOT modify `src/` or `HemogridWinApp.psm1`.

## Requirements
Implement focused, deterministic test cases inside `tests/winapp/04_commands_menus_overlays.ps1` (each using a clean temp `.hemo` workbook and `try { ... } finally { Stop-HemoSession ... }`):

1. **Command Bar (`:`) & Tab Completion:**
   - Open command bar with `:`, test `:set B2 42`, `:goto C5`, `:width B 20`, `:height 2 28`, `:format B2 currency`.
   - Test `Tab` completion (e.g., type `:for` + `Tab` + ` B2 bold` + `Enter`).
   - Test `Esc` cancels command bar without executing a partial command.
   - Save (`:w`) and verify the canonical `.hemo` file and `hemo.exe read` match expected cells, format, width, and height.

2. **Keyboard-Only Top Menu Bar (`F10`, `Ctrl+f/e/v/s/h`):**
   - Open menu via `F10` and `Ctrl+v`, navigate sections (`Right`/`Left`/`h`/`l`) and items (`Down`/`Up`/`j`/`k`), and toggle `View -> Gridlines` via `Enter`.
   - Capture optional screenshot when `-CaptureScreenshots` is enabled.
   - Verify `Esc` closes the menu without discarding an active Visual selection (enter Visual, open menu with `Ctrl+e`, press `Esc`, press `d` — verify the selected range is cleared).
   - Verify `File -> Open` prefills `:e ` in the command bar (cancel with `Esc`).

3. **Search Mode (`/` + `n` / `N`):**
   - Seed a workbook with searchable values at `A2` (`"alpha"`), `B5` (`"alpha"`), and `C1` (`"beta"`).
   - Press `/`, type `alpha`, press `Enter` -> jumps to first match (`A2`); press `n` -> jumps to second match (`B5`); enter Insert (`i`) and replace with `"found"`, commit (`Esc`), save (`:w`).
   - Verify `B5` is `"found"` and `A2` is still `"alpha"`.

4. **Help Overlay (`?`):**
   - Press `?` to open the searchable key reference overlay, type a filter (e.g. `grid`), press `Backspace`, optionally capture a screenshot (`-CaptureScreenshots`), press `Esc` to close.
   - Verify Normal mode is restored by performing a subsequent edit + `:w` and asserting the saved cell value.

5. **External File Change Coordination (`:w` conflict, `:w!` force, `:e!` reload):**
   - Open a seeded `.hemo` file in `hemo.exe ui`.
   - Modify `A1` in the UI (unsaved), AND externally modify the file on disk (e.g., via `hemo.exe mutate` or writing a new canonical `.hemo` file).
   - Attempt `:w` in the UI — verify the external disk content was NOT overwritten (revision conflict protection).
   - Case A: run `:w!` in the UI and verify the UI edit is now persisted on disk.
   - Case B (second session): after external disk change, run `:e!`, then edit another cell + `:w` and verify the externally written cell was reloaded into the session.

6. **Documentation (`README.md`):**
   - Add a short, accurate section documenting how to install `winapp` (`winget install Microsoft.winappcli --source winget`) and run `powershell -ExecutionPolicy Bypass -File tests/winapp/run_winapp_tests.ps1` (including `-Build`, `-Filter`, `-CaptureScreenshots`, and the interactive unlocked desktop requirement).

7. **Hygiene:**
   - Strictly keyboard-only (no `winapp ui click`).
   - No `"Excel"` naming anywhere.

## Acceptance Criteria
- `powershell -ExecutionPolicy Bypass -File tests/winapp/run_winapp_tests.ps1 -Filter 04_commands_menus_overlays` passes with 0 failures and 0 orphan `hemo.exe` processes.
- Full `run_winapp_tests.ps1` suite passes with 0 failures.
- Append handoff entry to `HANDOFF_LOG.md`.
