# Task P19B: Finance-Team Demo Verification Suite & 5-Sheet Visual Screenshot Showcase

## Objective
Create an automated verification & sensitivity test script (`examples/verify_demo.ps1`) and capture live Windows native UI screenshots of all 5 sheets of `examples/acme_3statement_model.hemo` (`Assumptions`, `IncomeStatement`, `BalanceSheet`, `CashFlow`, `DCF`) so we can verify both **100% financial integrity under stress** and **clean visual presentation** on every single tab!

## Prerequisites
- Task `P19A` completed (`examples/acme_3statement_model.hemo` and `examples/README.md` created and passing `hemo.exe check`).

## Allowed Files
- `examples/verify_demo.ps1` (new)
- `examples/capture_demo_screenshots.ps1` (new — keyboard-only WinApp screenshot capture across all 5 sheets, zero pointer code)
- `examples/README.md` (add verification & screenshot commands)
- `examples/acme_3statement_model.hemo` (ONLY minor column-width/layout tweaks if visual screenshot inspection reveals any text clipping or overflow!)
- `HANDOFF_LOG.md`

Do NOT modify `src/`, `tests/`, or `docs/CONTRACTS.md`.

## Requirements

### 1. Automated Integrity & Sensitivity Verification Script (`examples/verify_demo.ps1`)
Create a PowerShell 5.1 script that verifies `examples/acme_3statement_model.hemo` end-to-end against `hemo.exe`:
1. **Clean Check & File Metrics:**
   - Runs `hemo.exe check examples/acme_3statement_model.hemo` (asserts exit 0, 5 sheets, 0 diagnostics).
   - Measures cold-load `check` wall time (ms), raw `.hemo` bytes, and gzipped bytes.
2. **Baseline Tie-Out Assertions:**
   - Reads `BalanceSheet` Balance Check row across all 7 years (`FY24A`–`FY30E`) -> asserts every year is `0` (`abs(v) < 1e-6`) and displays `"-"`.
   - Reads `DCF` Enterprise Value, Implied Equity Value, and Implied Share Price -> asserts positive finite values and zero errors across the entire 5×5 sensitivity table.
   - Runs `hemo.exe explain` on Net Income (`IncomeStatement`) and Implied Share Price (`DCF`) -> asserts exit 0 and multi-sheet precedent tracing.
3. **Live Sensitivity Stress Tests (on isolated temp copies, never modifying the committed demo):**
   - **Stress 1 (Upside Growth):** Increase FY26E–FY30E revenue growth by +2% via `hemo.exe mutate --stdin` -> assert `hemo.exe check` exit 0, Balance Sheet Check stays `0` across all 7 years, and Implied Share Price **increases**!
   - **Stress 2 (Higher WACC):** Increase WACC from `10.0%` to `12.0%` -> assert Implied Share Price **decreases** and Balance Sheet Check stays `0`.
   - **Stress 3 (Zero-Revenue `DIV()` Resilience):** Set FY26E Revenue growth / base driver or a test cell so revenue hits `0` (or verify `DIV()` margin cell with 0 revenue) -> assert **zero `#DIV/0!` errors**!
4. Prints a crisp PASS/FAIL summary table and exits `0` only if every single check passes.

### 2. 5-Sheet Visual Screenshot Capture (`examples/capture_demo_screenshots.ps1`)
Create a keyboard-only PowerShell 5.1 script (reusing `tests/winapp/HemogridWinApp.psm1`, zero mouse/pointer code, `Stop-HemoSession` in `finally`, 0 orphan processes):
- Launches `hemo.exe ui examples/acme_3statement_model.hemo`.
- Captures a screenshot of each of the 5 sheets by cycling with `gt`:
  1. `01-assumptions.png`
  2. `02-income-statement.png`
  3. `03-balance-sheet.png`
  4. `04-cash-flow.png`
  5. `05-dcf.png`
- Saves screenshots under `tests/winapp/artifacts/demo-<timestamp>/` (which is already gitignored!).
- Visually inspect the captured screenshots (or verify column widths so zero headers/labels/numbers clip) and fix any column width in `examples/acme_3statement_model.hemo` if needed, re-running `verify_demo.ps1` afterward.

### 3. Hygiene
- Strictly NO mouse/pointer handlers and NO `"Excel"` naming anywhere.
- PowerShell 5.1 compatible.

## Verification & Acceptance Criteria
- `powershell -ExecutionPolicy Bypass -File examples/verify_demo.ps1` -> exit 0, all baseline + sensitivity checks PASS.
- `powershell -ExecutionPolicy Bypass -File examples/capture_demo_screenshots.ps1` (via visible PowerShell host if needed for foreground focus) -> exit 0, all 5 PNGs created, 0 orphan `hemo.exe` processes.
- `blood.exe check`, `blood.exe lint`, `blood.exe test` -> 393 passed, 0 failed, 0 skipped.
- Append handoff entry with `verify_demo.ps1` metrics and exact screenshot directory path to `HANDOFF_LOG.md`.
