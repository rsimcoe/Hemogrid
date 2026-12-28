# Task P18D: SEC 10-K Income Statement Golden Conformance, WinApp Visual E2E & Docs Update

## Objective
Validate Phase 18 end-to-end by building a realistic **SEC Regulation S-X Income Statement** conformance test (exercising `DIV()`, accounting/comma/percent/date formats, `align:center-across` 3-line headers, `indent:1` OpEx hierarchy, `border:subtotal`, `border:total` double accounting underlines, and `fg:#0000FF` inputs), adding a keyboard-only WinApp visual E2E test (`tests/winapp/10_sec_formatting.ps1`), and updating `README.md`, `shortcuts.html`, and `functions.html`.

## Prerequisites
- Tasks `P18A`, `P18B`, and `P18C` completed and verified (`blood.exe check`, `lint`, `test` all pass).

## Allowed Files
- `tests/conformance/sec_statement_test.blood` (new)
- `tests/winapp/10_sec_formatting.ps1` (new)
- `README.md`
- `shortcuts.html`
- `functions.html`
- `HANDOFF_LOG.md`

Do NOT modify any files under `src/`.

## Requirements

### 1. Golden SEC 10-K Income Statement Conformance Test (`tests/conformance/sec_statement_test.blood`)
Create a conformance test parsing a complete SEC-style `.hemo 1` Consolidated Statement of Operations (`IncomeStatement` sheet, 3 years FY2024–FY2026):
- **3-line centered header using `align:center-across` (ZERO merged cells!):**
  - `A1: "ACME CORPORATION"` (`format A1:D1 align:center-across`, `format A1 bold`)
  - `A2: "Consolidated Statements of Operations"` (`format A2:D2 align:center-across`, `format A2 bold`)
  - `A3: "(in thousands, except per share data)"` (`format A3:D3 align:center-across`, `format A3 italic`)
- **Period headers (row 5):** `B5..D5` using `=DATE(2024,12,31)`..`=DATE(2026,12,31)` formatted with `date:my` (`Dec-24`, `Dec-25`, `Dec-26`) + `border:bottom` + `bold`.
- **Statement body:**
  - Revenue (top row: `accounting:0` -> `$125,000`), Cost of Revenue (`comma:0` -> `(50,000)` negative or positive), **Gross Profit** (`border:subtotal`, `bold`, `comma:0`), **Gross Margin %** (`=DIV(B7, B6)`, `percent:1`, `italic`).
  - Operating Expenses header + indented sub-lines (`indent:1`: `Research & Development`, `Sales & Marketing`, `General & Administrative`), **Total Operating Expenses** (`border:subtotal`), **Operating Income** (`border:subtotal`, `bold`), **Operating Margin %** (`=DIV(B13, B6)`, `percent:1`, `italic`).
  - Interest & Other (`comma:0`, including a negative number displaying in parentheses `(1,250)` and a `0` displaying as `-`).
  - **Net Income** (`border:total` double accounting underline, `bold`, `accounting:0` -> `$32,450`).
  - Inputs styled with `fg:#0000FF`.
- **Automated Assertions:**
  1. `codec.parse_hemo` + `Engine.from_workbook` -> 0 diagnostics.
  2. Exact formatted display strings verified (`"$125,000"`, `"(1,250)"`, `"-"`, `"60.0%"`, `"Dec-26"`, etc.).
  3. Zero-revenue stress test: set `B6 = 0` -> `DIV(B7, B6)` margin cell cleanly evaluates to `0.0` (`"0.0%"`) with **zero `#DIV/0!` errors**!
  4. Canonical save (`codec.write_hemo`) coalesces ranges cleanly and round-trips (`parse_hemo(write_hemo(wb)) == Ok(wb)`) with byte-identical second save.

### 2. Keyboard-Only WinApp E2E & Screenshot Test (`tests/winapp/10_sec_formatting.ps1`)
Create a keyboard-only WinApp E2E test (isolated temp workspace, `Stop-HemoSession` in `finally`, verified via `hemo.exe check`/`read`, zero pointer code):
- Open a seeded SEC Income Statement `.hemo` workbook in `hemo.exe ui`.
- Run `:freeze B6` (locking headers + col A), navigate down, run `:format B15 border:total`, `:format A1:D1 align:center-across`, capture screenshot `10-sec-income-statement.png` when `-CaptureScreenshots` is set, save (`:w`), quit (`:q`), and verify canonical file & `hemo.exe check` exit 0.

### 3. Update Docs & Second-Screen Cheat Sheets (`README.md`, `shortcuts.html`, `functions.html`)
- `README.md`: document `DIV()`, new SEC/accounting format tokens, and `:freeze` / `:unfreeze`.
- `shortcuts.html`: update command count (`32 -> 34`), add `:freeze` / `:unfreeze`, and update the **Format Tokens** card with `accounting`, `comma`, `percent:N`, `date:iso|us|my`, `italic`, `fg:#RRGGBB`, `border:top|bottom|subtotal|total`, `align:center-across`, `indent:0-4`.
- `functions.html`: update function count (`48 -> 49`) and add `DIV(num, den, [fallback])` to **Arithmetic** (or **Financial**).

### 4. Hygiene
- Strictly NO mouse/pointer handlers and NO `"Excel"` naming anywhere.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped)
- Run filtered WinApp test: `powershell -ExecutionPolicy Bypass -File tests/winapp/run_winapp_tests.ps1 -Filter 10_sec_formatting -CaptureScreenshots` (via visible PowerShell host if needed) -> 1 passed, 0 failed, 0 orphans.
- Run full WinApp regression: `powershell -ExecutionPolicy Bypass -File tests/winapp/run_winapp_tests.ps1` -> 10/10 scripts passed, 0 failed, 0 orphans.
- Append handoff entry to `HANDOFF_LOG.md`.
