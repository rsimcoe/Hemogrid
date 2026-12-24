# Task P8B: WinApp CLI Automated Tests — Data Entry, Formulas & Keyboard Navigation

## Objective
Implement `tests/winapp/02_data_entry_and_nav.ps1` using the `HemogridWinApp.psm1` harness (from P8A) to verify real keyboard-driven navigation, Insert/Normal mode transitions, data entry, formula evaluation, and invalid formula rejection in the native `hemo.exe ui` window.

## Prerequisites
- Task P8A completed (`tests/winapp/HemogridWinApp.psm1` and `tests/winapp/run_winapp_tests.ps1` exist and pass).

## Allowed Files
- `tests/winapp/02_data_entry_and_nav.ps1`
- `HANDOFF_LOG.md`

Do NOT modify `src/` or `HemogridWinApp.psm1` (unless a blocking bug is found; if so, stop and note it in `HANDOFF_LOG.md`).

## Requirements
Implement focused, deterministic test cases inside `tests/winapp/02_data_entry_and_nav.ps1` (each using a clean temp `.hemo` workbook and `try { ... } finally { Stop-HemoSession ... }`):

1. **Initial Normal Mode & Motion Keys (`h j k l`, Arrows, `gg`, `G`, `Home`, `End`):**
   - Start on `A1` in Normal mode.
   - Verify moving with `l` / `j` / `h` / `k` and arrow keys lands on exact target cells by entering markers (`i` -> text -> `escape`).
   - Populate cells across rows/columns, then verify `gg` returns to `A1`, `G` moves to last populated row, `Home` moves to column `A`, and `End` moves to last populated column.

2. **Insert Mode Entry, Commit (`Esc`, `Enter`, `Tab`) & Cancel (`Ctrl+c`):**
   - Enter Insert via `i` and via `Enter`.
   - Verify `Esc` in Insert **commits** the edit and returns to Normal (does NOT discard).
   - Verify `Ctrl+c` in Insert **cancels** the edit and restores the previous cell value.
   - Verify `Enter` commits and moves down, `Shift+Enter` commits and moves up, `Tab` commits and moves right, `Shift+Tab` commits and moves left.

3. **Typed Data Entry & Formula Recalculation:**
   - Enter text (`"Rent"`, `"Food"`), numbers (`1200`, `350.5`), boolean (`true`), and formulas (`=SUM(B2:B3)`, `=B4*(1+B5)`).
   - Save with `:w` and verify via `hemo.exe read --range A1:B6` and `hemo.exe check` that:
     - Stored inputs match exact types/formulas,
     - Evaluated values/display strings match expected results (`1550.5`, etc.).
   - Edit `B2` to a new number (`1500`), save with `:w`, and verify dependent formulas recalculated accurately.

4. **Invalid Formula Atomic Rejection:**
   - Put a valid formula (e.g. `=10+5`) in `C1` and commit.
   - Re-enter Insert on `C1`, type an invalid formula (e.g. `=SUM(`), press `Enter` or `Esc`, then cancel/save.
   - Verify via `:w` + `hemo.exe read` that `C1` still holds the prior valid formula `=10+5` (value `15`) and the workbook remains valid (`hemo.exe check` exits `0`).

5. **Hygiene:**
   - Strictly keyboard-only (no `winapp ui click`).
   - No `"Excel"` naming anywhere.

## Acceptance Criteria
- `powershell -ExecutionPolicy Bypass -File tests/winapp/run_winapp_tests.ps1 -Filter 02_data_entry_and_nav` passes with 0 failures and 0 orphan `hemo.exe` processes.
- Full `run_winapp_tests.ps1` suite passes.
- Append handoff entry to `HANDOFF_LOG.md`.
