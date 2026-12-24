# Task P8C: WinApp CLI Automated Tests — Visual Selection, Copy/Paste, Clear & Undo/Redo

## Objective
Implement `tests/winapp/03_visual_clipboard_undo.ps1` using `HemogridWinApp.psm1` (from P8A) to verify Visual mode range selection, copy/paste with formula reference translation, content clearing, undo/redo transactions, and Visual-targeted formatting commands in the real `hemo.exe ui` window.

## Prerequisites
- Task P8A completed (`tests/winapp/HemogridWinApp.psm1` and `tests/winapp/run_winapp_tests.ps1` exist and pass).

## Allowed Files
- `tests/winapp/03_visual_clipboard_undo.ps1`
- `HANDOFF_LOG.md`

Do NOT modify `src/` or `HemogridWinApp.psm1`.

## Requirements
Implement focused, deterministic test cases inside `tests/winapp/03_visual_clipboard_undo.ps1` (each using a clean temp `.hemo` workbook and `try { ... } finally { Stop-HemoSession ... }`):

1. **Visual Selection, Copy (`y`) & Paste (`p`) with Top-Left Placement:**
   - Seed a `.hemo` workbook with values in `A1:B2` (e.g., `10`, `20`, `30`, `40`).
   - Open in `hemo.exe ui`, select `A1:B2` using `v` + `l` + `j`, press `y` (copy).
   - Navigate to `D3`, press `p` (paste).
   - Save (`:w`) and verify via `hemo.exe read --range D3:E4` that the 2x2 block was pasted with its top-left at `D3` (not paste-after).

2. **Formula Reference Translation (Relative vs. Absolute `$`):**
   - Seed a `.hemo` workbook with numbers in `A1:A3` and `B1:B3`, plus formulas in `C1`: `=A1+$B$1`, and `C2`: `=A$1+$B2`.
   - Copy `C1:C2` via Visual selection + `y`, navigate to `D2`, press `p`, save (`:w`).
   - Verify via `hemo.exe read --range D2:D3` that:
     - `D2` translated to `=B2+$B$1` and evaluates accurately,
     - `D3` translated to `=B$1+$B3` and evaluates accurately.

3. **Clear Contents (`d`) Without Deleting Rows/Columns:**
   - Seed `A1:C2` with values.
   - Select `A1:B1` in Visual mode and press `d`.
   - Save (`:w`) and verify `A1` and `B1` are empty while `C1` and row 2 remain at their original addresses (no row/column shift).

4. **Transactional Undo (`u`) & Redo (`Ctrl+r`):**
   - Perform a multi-cell paste or Visual clear (`d`), then press `u`.
   - Save (`:w`) and verify all affected cells are restored in a single undo step.
   - Press `Ctrl+r`, save (`:w`), and verify the multi-cell operation is cleanly reapplied.

5. **Visual Selection + Command Targeting (`:format`):**
   - Select a range in Visual mode (e.g., `B2:B3`), press `:`, run `format currency`, save (`:w`).
   - Verify via `hemo.exe read --range B2:B3` (or canonical `.hemo` file content) that both `B2` and `B3` received the `currency` format.

6. **Hygiene:**
   - Strictly keyboard-only (no `winapp ui click`).
   - No `"Excel"` naming anywhere.

## Acceptance Criteria
- `powershell -ExecutionPolicy Bypass -File tests/winapp/run_winapp_tests.ps1 -Filter 03_visual_clipboard_undo` passes with 0 failures and 0 orphan `hemo.exe` processes.
- Full `run_winapp_tests.ps1` suite passes.
- Append handoff entry to `HANDOFF_LOG.md`.
