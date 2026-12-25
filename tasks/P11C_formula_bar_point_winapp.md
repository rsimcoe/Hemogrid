# Task P11C: Formula Bar & Point Mode WinApp E2E Tests and Docs

## Objective
Add a dedicated automated Windows UI E2E test (`tests/winapp/07_formula_bar_and_point_mode.ps1`) verifying the new top Formula Bar and keyboard Formula Point Mode against the real `hemo.exe` window, ensure the full WinApp test suite passes with `-Build`, and document both features in `README.md`.

## Prerequisites
- Tasks `P11A` and `P11B` completed and passing `blood.exe test`.

## Allowed Files
- `tests/winapp/07_formula_bar_and_point_mode.ps1`
- `tests/winapp/01_smoke.ps1` .. `tests/winapp/06_launcher.ps1` (ONLY if an existing assertion needs updating for the top Formula Bar; do not weaken any existing assertions)
- `README.md`
- `HANDOFF_LOG.md`

Do NOT modify `src/` unless a genuine bug is uncovered during E2E testing (if so, document it clearly in `HANDOFF_LOG.md` before fixing or escalate).

## Requirements

### 1. New WinApp E2E Test (`tests/winapp/07_formula_bar_and_point_mode.ps1`)
Follow the exact conventions of `tests/winapp/02_data_entry_and_nav.ps1` and `tests/winapp/05_multi_sheet.ps1`:
- Auto-discovered by `tests/winapp/run_winapp_tests.ps1` via the `^[0-9][0-9]_.*\.ps1$` naming pattern.
- Import `HemogridWinApp.psm1` (`Import-Module (Join-Path $PSScriptRoot 'HemogridWinApp.psm1') -Force`).
- Strictly **keyboard-only** (`Send-HemoKeys`, `Send-HemoText`, `Get-HemoUiTree`, `Save-HemoScreenshot`, `Assert-HemoCell`, `Assert-HemoTrue`). Never use pointer/mouse automation.
- Always wrap every test case in `try { ... } finally { if ($null -ne $session) { Stop-HemoSession -Session $session } }` so 0 orphan `hemo.exe` processes remain.
- When `$env:HEMO_WINAPP_CAPTURE -eq '1'`, save screenshots (e.g. `07-formula-bar-normal.png`, `07-formula-point-range.png`) via `Save-HemoScreenshot` so visual inspection of the top Formula Bar and cyan range highlight is effortless.

Implement these focused test cases:
1. **`formula_bar_display_and_edit`:**
   - Seed a temp workbook with `A1: number 10`, `A2: number 20`, `A3: number 30`, `B1: number 5`.
   - Launch `hemo.exe ui` on the workbook.
   - Verify UI tree contains `Hemogrid` (`Get-HemoUiTree`), optionally capture `07-formula-bar-normal.png`.
   - Move to `B2` (`l`, `j`), press `i`, type `=A1*2`, press `escape` (commit via top Formula Bar).
   - Save (`:w`), verify `B2` has `InputText '=A1*2'`, `Value 20`, `Display '20'`.
2. **`point_mode_single_cell_and_operators`:**
   - On the seeded workbook (`A1=10`, `B1=5`), navigate to `C1` (`l`, `l`).
   - Press `i`, type `=` (`Send-HemoText -Text '='`).
   - Press `left` (picks `B1`), type `+` (`Send-HemoText -Text '+'`), press `left`, `left` (picks `A1`), press `enter`.
   - Save (`:w`), verify `C1` has `InputText '=B1+A1'`, `Value 15`, `Display '15'`.
3. **`point_mode_range_and_f4_absolute`:**
   - Navigate to `C2` (`l`, `l`, `j` from `A1`, or continue from `C2` right after the `enter` in case 2).
   - Press `i`, type `=SUM(` (`Send-HemoText -Text '=SUM('`).
   - Press `left`, `left`, `up` (points to `A1`).
   - Press `shift+down`, `shift+down` (extends picked range to `A1:A3`).
   - Optionally capture `07-formula-point-range.png` while pointing at `A1:A3`.
   - Press `f4` (cycles `A1:A3` -> `$A$1:$A$3`).
   - Type `)` (`Send-HemoText -Text ')'`), press `enter`.
   - Save (`:w`), verify `C2` has `InputText '=SUM($A$1:$A$3)'`, `Value 60`, `Display '60'`.
4. **`point_mode_cancel_and_plain_text`:**
   - Navigate to `C3`, press `i`, type `=`, press `left` (enters Point mode), press `ctrl+c` (cancels entire edit).
   - Navigate to `D1`, press `i`, type `plain_label`, press `escape` (verify plain text editing is unaffected).
   - Save (`:w`), verify `C3` is absent/empty (`Read-HemoRange -Range 'C3'` has count 0) and `D1` has `InputText 'plain_label'`, `Value 'plain_label'`.
   - Run `hemo.exe check` on the saved workbook and verify exit code 0 and `ok == true`.

### 2. Documentation (`README.md`)
- Document the **Formula Bar** (always visible beneath the top menu bar showing active cell/selection address and raw input/formula, and hosting live editing in Insert mode).
- Document **Formula Point Mode** shortcuts:
  - `Arrows` / `PageUp` / `PageDown` after `=`, `(`, `,`, or an operator in a formula to pick cells
  - `Shift+Arrows` to extend a cell range (e.g. `A1:A5`)
  - `F4` to cycle `$` absolute markers (`A1` -> `$A$1` -> `A$1` -> `$A1`)
  - `F2` to toggle Point mode manually
  - Typing any operator/delimiter (`)`, `,`, `+`, etc.) to accept the reference and keep typing

### 3. Hygiene
- Strictly NO mouse/pointer automation.
- Strictly NO `"Excel"` naming anywhere.

## Verification & Acceptance Criteria
- `powershell -ExecutionPolicy Bypass -File tests/winapp/run_winapp_tests.ps1 -Build -Filter 07_formula_bar_and_point_mode -CaptureScreenshots` -> passes with 0 failures and 0 orphan processes.
- Full WinApp regression run: `powershell -ExecutionPolicy Bypass -File tests/winapp/run_winapp_tests.ps1` -> ALL tests (`01_smoke` through `07_formula_bar_and_point_mode`) pass with 0 failures and 0 orphan `hemo`/`Hemogrid` processes.
- `blood.exe check`, `blood.exe lint`, and `blood.exe test` all pass.
- Append handoff entry to `HANDOFF_LOG.md`.
