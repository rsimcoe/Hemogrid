# Task P20D: Help Drawer WinApp E2E, Visual Verification & Docs Update

## Objective
Add a dedicated WinApp E2E test (`tests/winapp/11_help_drawer_and_docs.ps1`) that visually verifies the Concept B multi-column Help drawer over a populated spreadsheet (confirming crisp readability and zero grid bleed-through), updates user documentation (`README.md` and `shortcuts.html`), and runs the full release build + WinApp regression suite.

## Prerequisites
- Tasks `P20A`, `P20B`, and `P20C` completed and passing.

## Allowed Files
- `tests/winapp/11_help_drawer_and_docs.ps1` (new file)
- `README.md`
- `shortcuts.html`
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/eval/`, `src/codec/`, `src/engine/`, `src/effects/`, `src/commands/`, `src/cli/`, or `src/ui/`.

## Requirements

### 1. WinApp E2E Test (`tests/winapp/11_help_drawer_and_docs.ps1`)
Follow the exact structure of `tests/winapp/08_ux_alignment_and_command_bar.ps1` and `tests/winapp/10_sec_formatting.ps1` (auto-discovered by `run_winapp_tests.ps1`, keyboard-only, `try { ... } finally { Stop-HemoSession ... }`):

1. Seed a temporary `.hemo` workbook with populated rows (`A1:D40` or sample data across rows 1–35) so that grid cells and row numbers sit directly behind the lower portion of the viewport (this specifically proves the old bleed-through bug is fixed!).
2. Launch `hemo.exe ui <temp.hemo>`.
3. Press `?` to open the Concept B multi-column Help drawer:
   - Assert UI tree contains `"Key reference"`, `"Filter key reference"`, `"NAVIGATION"`, `"EDITING & VISUAL"`, `"SHEETS & VIEW"`, and `"COMMANDS & MODES"`.
   - Capture screenshot `11-help-drawer-full.png`.
4. Type `sheet` into the filter field:
   - Assert UI tree still contains `"SHEETS & VIEW"` and `:sheet-new`.
   - Capture screenshot `11-help-drawer-filtered.png`.
5. Press `Esc` to close the Help drawer:
   - Assert `"Filter key reference"` is absent from the UI tree.
6. Press `Ctrl+H` to open the Help menu:
   - Assert UI tree contains `"Shortcuts Guide (HTML)"` and `"Functions Guide (HTML)"`.
   - Capture screenshot `11-help-menu.png`.
   - Press `Esc` to close menu, then `:q` to quit cleanly.
7. **Important:** Do NOT trigger `Ctrl+O`, `Ctrl+F`, or `:docs` in the live WinApp E2E test so CI runs never spawn real external browser windows (the browser launch path is already verified deterministically via `MockExternalOpen` in `P20C`).

### 2. Documentation Updates (`README.md` & `shortcuts.html`)
- **`README.md`:**
  - Document the multi-column `?` Key Reference drawer, `Ctrl+O` / `Ctrl+F` to open `shortcuts.html` / `functions.html` in the browser, and `:docs [shortcuts|functions]`.
- **`shortcuts.html`:**
  - Add `:docs [shortcuts|functions]` and the Help drawer shortcuts (`Ctrl+O` -> `shortcuts.html`, `Ctrl+F` -> `functions.html`) to the appropriate section(s) of `shortcuts.html` so the HTML guide stays in sync with the in-app Help drawer.

### 3. Visual Inspection & Full Regression
- Run `powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1 -Release` -> exit 0.
- Run `blood.exe test` -> 0 failed, 0 skipped.
- Run filtered WinApp test in a visible PowerShell host:
  `powershell -ExecutionPolicy Bypass -File tests/winapp/run_winapp_tests.ps1 -Filter 11_help_drawer_and_docs -CaptureScreenshots`
  and inspect the captured screenshots (`11-help-drawer-full.png`, `11-help-drawer-filtered.png`, `11-help-menu.png`) to confirm:
  - Solid opaque drawer background with zero gridline or row-number bleed-through.
  - All 4 category columns are legible, well-spaced, and not overlapping.
  - Header bar shows `"Key reference"`, filter box, match counter, and `Ctrl+O`/`Ctrl+F` hints cleanly.
- Run full WinApp regression suite (`tests/winapp/run_winapp_tests.ps1`) -> all tests `01` through `11` pass with 0 failures and 0 orphan `hemo.exe`/`Hemogrid.exe` processes.

### 4. Hygiene
- Strictly NO mouse/pointer handlers anywhere.
- Strictly NO `"Excel"` naming anywhere.

## Verification & Acceptance Criteria
- `blood.exe test` -> 0 failed, 0 skipped
- Release build (`scripts/build-windows.ps1 -Release`) -> exit 0
- `11_help_drawer_and_docs` WinApp test passes with clean screenshots verified
- Full WinApp regression (`01`..`11`) passes with 0 failures and 0 orphan processes
- Append handoff entry to `HANDOFF_LOG.md`.
