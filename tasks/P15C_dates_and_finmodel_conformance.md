# Task P15C: Date Serial Functions & Golden 3-Statement + DCF Conformance Evaluation

## Objective
1. Implement the core spreadsheet date serial functions (`DATE`, `YEAR`, `MONTH`, `DAY`, `EDATE`, `EOMONTH`) in `src/eval/functions.blood` using standard 1900-epoch spreadsheet serial numbers (as specified in `docs/PRODUCT_GUIDE.md` §8.1: *"Dates are stored as spreadsheet serial numbers"*).
2. Build a **Golden 3-Statement + 5-Year DCF Financial Model Conformance Evaluation** (`tests/conformance/finmodel_test.blood` + `benchmarks/finmodel_golden.hemo` or inline `.hemo` fixture) proving that Hemogrid can natively express, calculate, cross-sheet-explain, and sensitivity-test a real investment-grade financial model with **zero workarounds**—satisfying **Gate 1** in `docs/EVALUATION_FRAMEWORK.md`!

## Prerequisites
- Tasks `P15A` and `P15B` completed and verified (`blood.exe check`, `lint`, `test` all pass).

## Allowed Files
- `src/eval/functions.blood`
- `src/eval/coerce.blood` (optional pure Gregorian/serial date helpers)
- `tests/conformance/functions_test.blood`
- `tests/conformance/finmodel_test.blood` (new golden financial model conformance test)
- `README.md` (optional brief note on expanded financial/lookup/date function coverage if appropriate)
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/codec/`, `src/engine/`, `src/commands/`, `src/cli/`, `src/effects/`, or `src/ui/`.

## Requirements

### 1. Pure Spreadsheet Date Serial Math (`src/eval/coerce.blood` or `src/eval/functions.blood`)
Use standard 1900 spreadsheet serial numbering (where `1900-01-01 = 1`, `1900-02-28 = 59`, `1900-03-01 = 61`, `2000-01-01 = 36526`, `2026-12-31 = 46387` — i.e., standard Lotus/spreadsheet 1900 epoch with the well-known serial 60 leap-day offset for dates >= 1900-03-01 so every modern date serial matches spreadsheet files identically!):
- Document the exact epoch convention clearly in comments (`serial 1 = 1900-01-01`; `serial >= 61` maps to Gregorian dates `>= 1900-03-01` via civil-from-days / Howard Hinnant algorithm; negative serials `< 0` -> `#NUM!`).
- Implement and register 6 functions in `FunctionId` and `function_specs()`:
  1. **`DATE(year, month, day)`** (`min_args: 3, max_args: Some(3)`):
     - Truncates arguments to integers. If `0 <= year < 1900`, adds `1900` (standard spreadsheet behavior); if `year < 0` or `year >= 10000` -> `#NUM!`.
     - Handles month/day overflow and underflow naturally (e.g., `DATE(2026, 13, 1) == DATE(2027, 1, 1)`, `DATE(2026, 3, 0) == DATE(2026, 2, 28)`).
  2. **`YEAR(serial_number)`** (`min_args: 1, max_args: Some(1)`): returns Gregorian year as `Number`. Negative serial -> `#NUM!`.
  3. **`MONTH(serial_number)`** (`min_args: 1, max_args: Some(1)`): returns month `1..=12`. Negative serial -> `#NUM!`.
  4. **`DAY(serial_number)`** (`min_args: 1, max_args: Some(1)`): returns day of month `1..=31`. Negative serial -> `#NUM!`.
  5. **`EDATE(start_date, months)`** (`min_args: 2, max_args: Some(2)`):
     - Shifts `start_date` by `trunc(months)` calendar months, clamping the day to the target month's last day (e.g., `EDATE(DATE(2024, 1, 31), 1) == DATE(2024, 2, 29)`, `EDATE(DATE(2025, 1, 31), 1) == DATE(2025, 2, 28)`).
  6. **`EOMONTH(start_date, months)`** (`min_args: 2, max_args: Some(2)`):
     - Shifts `start_date` by `trunc(months)` calendar months and returns the **last day** of that month (e.g., `EOMONTH(DATE(2026, 1, 15), 0) == DATE(2026, 1, 31)`, `EOMONTH(DATE(2024, 1, 15), 1) == DATE(2024, 2, 29)`).

### 2. Golden 3-Statement + 5-Year DCF Conformance Test (`tests/conformance/finmodel_test.blood`)
Create a comprehensive conformance test that parses a complete multi-sheet `.hemo 1` financial workbook (`Assumptions`, `IncomeStatement`, `BalanceSheet`, `CashFlow`, `DCF`) using the newly added Phase 15 functions:
- **`Assumptions` sheet:** Base revenue, YoY growth rate, COGS %, OpEx %, Tax rate, CapEx %, D&A %, Debt balance, Interest rate, Loan term, WACC, Terminal growth rate, and Start Date (`=DATE(2026, 12, 31)`).
- **`IncomeStatement` sheet (5 forecast years, using `YEAR(EOMONTH(...))` headers):**
  - Revenue compounding via `^` (`=Assumptions!$B$2*(1+Assumptions!$B$3)^1`, etc.), COGS, Gross Profit, OpEx, EBITDA, D&A, EBIT, Interest Expense (linked to `PMT` / debt rate), EBT, Taxes, Net Income.
- **`BalanceSheet` sheet (5 years):**
  - Cash (linked from `CashFlow`), PP&E (prior PP&E + CapEx - D&A), Total Assets, Debt, Retained Earnings (prior + Net Income), Common Equity, Total L&E, and **Balance Check row (`=ROUND(TotalAssets - TotalLE, 6)`)** asserted to equal **`0.0` in all 5 years**!
- **`CashFlow` sheet (5 years):**
  - Net Income + D&A = CFO; -CapEx = CFI; Ending Cash = Beginning Cash + CFO + CFI.
- **`DCF` sheet:**
  - Unlevered FCF per year, Discount Factors via `^` (`=1/(1+WACC)^t`), `NPV(WACC, ...)` of FCFs, Terminal Value (`=FCF5*(1+g)/(WACC-g)`), PV of Terminal Value, Enterprise Value, `IRR` on an initial equity outlay + cash flows, and an `INDEX`/`MATCH` + `XLOOKUP` summary table pulling metrics by line-item name!
- **Automated Assertions:**
  1. `codec.parse_hemo` succeeds with 0 diagnostics; `engine.Engine.from_workbook` succeeds with 0 diagnostics.
  2. Balance Sheet tie-out check equals `0.0` across all 5 forecast years.
  3. DCF Enterprise Value and `IRR` match analytically verified values within `1e-4`.
  4. **Live Sensitivity Test:** Mutate `Assumptions!B3` (revenue growth) and `Assumptions!B12` (WACC) incrementally via `e.set_input(...)`:
     - Verify Balance Sheet **still ties out to `0.0`** in all 5 years!
     - Verify DCF Enterprise Value moves in the expected direction and matches a fresh full recalculation (`Engine.new`) bit-for-bit!
  5. **Cross-Sheet Audit Test:** Run `e.explain(...)` on Enterprise Value (and inject a temporary `WACC = g` `#DIV/0!` error) to verify `error_origin_key` traces cleanly back to the exact `DCF` / `Assumptions` cell across sheets!
  6. **Round-Trip Save Test:** `codec.write_hemo` -> `codec.parse_hemo` preserves every cell, formula, and coalesced format identically.

### 3. Date Conformance Tests (`tests/conformance/functions_test.blood`)
- Verify known serial anchors (`1900-01-01 = 1`, `1900-02-28 = 59`, `1900-03-01 = 61`, `2000-01-01 = 36526`, `2024-02-29 = 45351`, `2026-12-31 = 46387`).
- Verify `DATE` month/day rollover (`DATE(2026, 13, 1)`, `DATE(2026, 1, 0)`), `YEAR`/`MONTH`/`DAY` round-trip, `EDATE` month-end clamping on leap vs non-leap years, `EOMONTH` positive/zero/negative month offsets, and negative serial `#NUM!`.
- Verify `hemo.exe capabilities` reports **48 functions** (42 + 6).

### 4. Hygiene
- Pure `src/eval/`, zero host effects, no `"Excel"` naming, no mouse/pointer references.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped), including `tests/conformance/finmodel_test.blood`!
- `powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1 -Release` -> exit 0
- Smoke-test `hemo.exe capabilities` confirming **48 functions**.
- Append handoff entry to `HANDOFF_LOG.md` noting **Gate 1 (Financial Modeling Parity)** status.
