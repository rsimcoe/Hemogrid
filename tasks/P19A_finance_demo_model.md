# Task P19A: Flagship Finance-Team Linked 3-Statement + DCF Demo Workbook (`examples/acme_3statement_model.hemo`)

## Objective
Create a polished, investment-grade, fully linked **5-sheet corporate financial model** at `examples/acme_3statement_model.hemo` (plus a concise walkthrough guide at `examples/README.md`) demonstrating everything Hemogrid can do for day-to-day financial analyst work:
- **5 Linked Sheets:** `Assumptions`, `IncomeStatement`, `BalanceSheet`, `CashFlow`, `DCF`
- **7-Year Horizon:** 2 Historical years (`FY24A`, `FY25A`) + 5 Forecast years (`FY26E`–`FY30E`)
- **Full SEC Regulation S-X & Wall Street Formatting:** 3-line `align:center-across` titles, `Actuals` / `Forecast` `align:center-across` column banners, `date:my` period headers, `accounting:0` on first/total rows, `comma:0` on body rows, `percent:1` + `italic` on margin/growth rows using `=DIV(...)`, `indent:1` on sub-lines, `border:subtotal` on subtotals, `border:total` (double accounting underline!) on grand totals, and dark-mode-legible Wall Street colors (`fg:#60A5FA` light blue for hardcoded inputs, `fg:#34D399` emerald green for cross-sheet links, default white for same-sheet formulas).
- **100% Dynamic & Balanced:** Every derived number is a live formula (zero hardcoded outputs), Balance Sheet ties out to **`0.0` (`-`) in all 7 years**, and changing any assumption (growth, margins, working capital, tax rate, WACC) propagates seamlessly across all 5 sheets while keeping the Balance Sheet balanced!

## Prerequisites
- Phase 18 committed and verified (`blood.exe check`, `lint`, `test` -> 393 passed; release `hemo.exe` built with 49 functions, 34 commands, 27 format tokens).

## Allowed Files
- `examples/acme_3statement_model.hemo` (new)
- `examples/README.md` (new)
- `HANDOFF_LOG.md`

Do NOT modify `src/`, `tests/`, or `docs/CONTRACTS.md`.

## Requirements

### 1. Sheet Architecture & Financial Logic (`examples/acme_3statement_model.hemo`)
Design a realistic SaaS / Enterprise Software company (**ACME CORPORATION**, figures in `$ thousands`, except per-share data) across 5 sheets:

1. **`Assumptions` sheet:**
   - 3-line centered header (`A1:D1`, `A2:D2`, `A3:D3` via `align:center-across`).
   - Forecast operating drivers (blue inputs `fg:#60A5FA`):
     - Revenue YoY Growth (`FY26E`–`FY30E`, e.g., `18.0%`, `16.0%`, `14.0%`, `12.0%`, `10.0%` — or single driver / annual schedule in columns `D:H` or clean block in `B`).
     - Cost of Revenue % of Revenue (`28.0%`), R&D % (`18.0%`), S&M % (`22.0%`), G&A % (`10.0%`), D&A % (`5.0%`), CapEx % (`6.0%`).
     - Working Capital drivers (% of Revenue or COGS): AR % of Revenue (`14.0%`), Prepaid % of Revenue (`3.0%`), AP % of COGS (`15.0%`), Accrued Expenses % of OpEx (`12.0%`).
     - Effective Tax Rate (`24.0%`), Debt Interest Rate (`6.0%`), Annual Mandatory Debt Repayment (`5,000` or `PMT`-based schedule), Diluted Shares Outstanding (`10,000` thousand = 10M shares).
     - Valuation drivers: `WACC` (`10.0%`), `Terminal Growth Rate` (`3.0%`), Base Period End Date (`=DATE(2024,12,31)`).
   - Well-sized column widths (`width A 34`, `width B 14`, etc.) so zero labels or numbers truncate in `hemo.exe ui`!

2. **`IncomeStatement` sheet (Columns `B:C` = `FY24A`–`FY25A`, Columns `D:H` = `FY26E`–`FY30E`):**
   - Rows 1–3: 3-line SEC header (`ACME CORPORATION` / `Consolidated Statements of Operations` / `(in thousands, except per share data)`) using `align:center-across` across `A1:H1`, `A2:H2`, `A3:H3`.
   - Row 4: `Actuals` (`align:center-across` across `B4:C4`, `border:bottom`, `bold`) and `Forecast` (`align:center-across` across `D4:H4`, `border:bottom`, `bold`).
   - Row 5: Period end dates using `=DATE(2024,12,31)` and `=EOMONTH(..., 12)` formatted as `date:my` (`Dec-24`..`Dec-30`), `bold`, `border:bottom`.
   - Body (clean hierarchy with `indent:1` on sub-lines, `accounting:0` on Revenue & Net Income, `comma:0` on body lines, `percent:1` + `italic` on margin/growth rows using `=DIV(...)` so zero-revenue never throws `#DIV/0!`):
     - `Revenue` (historical inputs in `B:C` blue, forecast compounding formulas in `D:H`)
     - `YoY Growth %` (`=DIV(C6-B6, B6)`, `percent:1`, `italic`)
     - `Cost of Revenue` (negative or positive consistently — clearly labeled; using negative expenses e.g. `(35,000)` with `SUM` or positive expenses with subtraction, pick one clean SEC convention and apply it consistently across all statements!)
     - `Gross Profit` (`border:subtotal`, `bold`), `Gross Margin %` (`=DIV(...)`, `percent:1`, `italic`)
     - `Operating Expenses:` header + indented (`indent:1`) `Research & Development`, `Sales & Marketing`, `General & Administrative`
     - `Total Operating Expenses` (`border:subtotal`)
     - `EBITDA` (`bold`, `border:subtotal`), `EBITDA Margin %` (`=DIV(...)`, `percent:1`, `italic`)
     - `Depreciation & Amortization` (`indent:1`)
     - `Operating Income (EBIT)` (`bold`, `border:subtotal`), `Operating Margin %` (`=DIV(...)`, `percent:1`, `italic`)
     - `Interest Expense` (linked to prior period Debt on `BalanceSheet` * Interest Rate, green `fg:#34D399`)
     - `Income Before Taxes (EBT)` (`border:subtotal`)
     - `Income Tax Provision`
     - **`Net Income`** (`accounting:0`, `bold`, `border:total` double accounting underline!)
     - `Net Margin %` (`=DIV(...)`, `percent:1`, `italic`)
     - `Diluted EPS ($)` (`=DIV(NetIncome, Shares)`, `accounting:2`)

3. **`BalanceSheet` sheet (Columns `B:H` = `FY24A`–`FY30E`):**
   - Matching 3-line `align:center-across` SEC header (`Consolidated Balance Sheets`), `Actuals`/`Forecast` banners, and `date:my` period headers linked from `IncomeStatement`.
   - **Assets:**
     - `Current Assets:` header + indented (`indent:1`): `Cash & Cash Equivalents` (`B` historical blue input, `C:H` linked directly to `CashFlow` Ending Cash in green `fg:#34D399`), `Accounts Receivable`, `Prepaid & Other Current Assets`
     - `Total Current Assets` (`border:subtotal`, `bold`)
     - `Property, Plant & Equipment, net` (`C:H` roll-forward: prior PP&E + CapEx - D&A)
     - **`Total Assets`** (`accounting:0`, `bold`, `border:total` double underline!)
   - **Liabilities & Stockholders' Equity:**
     - `Current Liabilities:` header + indented (`indent:1`): `Accounts Payable`, `Accrued Expenses`
     - `Total Current Liabilities` (`border:subtotal`, `bold`)
     - `Long-Term Debt` (`C:H` roll-forward: prior Debt + CashFlow Debt Issuance/(Repayment))
     - `Total Liabilities` (`border:subtotal`, `bold`)
     - `Stockholders' Equity:` header + indented (`indent:1`): `Common Stock & APIC`, `Retained Earnings` (`C:H` roll-forward: prior RE + `IncomeStatement` Net Income)
     - `Total Stockholders' Equity` (`border:subtotal`, `bold`)
     - **`Total Liabilities & Equity`** (`accounting:0`, `bold`, `border:total` double underline!)
   - **`Balance Sheet Check`** (`=ROUND(TotalAssets - TotalLE, 4)`, formatted `accounting:0` -> displays `"-"` across all 7 years `FY24A`–`FY30E`!).

4. **`CashFlow` sheet (Columns `C:H` = `FY25A`–`FY30E`, since CF requires prior-year BS deltas; `B` can show `"N/A"` or historical `FY24A` summary — cleanest: `C:H` full 6-year linked statement `FY25A`–`FY30E` with `Actual` over `C` and `Forecast` over `D:H`!):**
   - Matching 3-line SEC header (`Consolidated Statements of Cash Flows`) & `date:my` headers.
   - **Operating Activities:** `Net Income` (linked from `IncomeStatement`), `Depreciation & Amortization`, `Change in Accounts Receivable` (`=-(CurrAR - PriorAR)`), `Change in Prepaid & Other`, `Change in Accounts Payable` (`=CurrAP - PriorAP`), `Change in Accrued Expenses`, **`Cash Flow from Operations (CFO)`** (`border:subtotal`, `bold`).
   - **Investing Activities:** `Capital Expenditures` (negative outflow), **`Cash Flow from Investing (CFI)`** (`border:subtotal`, `bold`).
   - **Financing Activities:** `Debt Issuance / (Repayment)`, **`Cash Flow from Financing (CFF)`** (`border:subtotal`, `bold`).
   - `Net Change in Cash` (`=CFO + CFI + CFF`), `Beginning Cash` (linked to prior period Ending Cash / FY24A BS Cash), **`Ending Cash`** (`accounting:0`, `bold`, `border:total` double underline!).

5. **`DCF` sheet (Valuation & Executive Summary):**
   - Matching 3-line SEC header (`Discounted Cash Flow Valuation & Sensitivity`).
   - 5-Year Unlevered Free Cash Flow schedule (`FY26E`–`FY30E`): `EBIT`, `Less: Cash Taxes` (`EBIT * TaxRate`), `NOPAT`, `Plus: D&A`, `Less: CapEx`, `Less: Change in NWC`, **`Unlevered Free Cash Flow (UFCF)`** (`border:subtotal`, `bold`), `Discount Factor` (`=1/(1+WACC)^t`), `PV of UFCF`.
   - Valuation Bridge: `Sum of PV of UFCF` (`=NPV(...)`), `Terminal Value (Gordon Growth)`, `PV of Terminal Value`, **`Implied Enterprise Value`** (`accounting:0`, `bold`, `border:total`), `Less: Total Debt` (from FY25A BS), `Plus: Cash & Equivalents` (from FY25A BS), **`Implied Equity Value`** (`accounting:0`, `bold`, `border:subtotal`), `Diluted Shares (000s)`, **`Implied Share Price ($)`** (`=DIV(EquityValue, Shares)`, `accounting:2`, `bold`, `border:total`).
   - **5×5 WACC × Terminal Growth Sensitivity Table** (dynamic formulas computing Implied Share Price across WACC `8.0%..12.0%` and Terminal Growth `2.0%..4.0%`, with `border:subtotal` headers and `accounting:2` formatting).
   - **Executive KPI Lookup Block** using `XLOOKUP` / `INDEX`+`MATCH` pulling FY26E–FY30E Revenue, EBITDA, Net Income, and Implied Share Price cleanly.

### 2. Canonicalize & Validate
- Run `hemo.exe format examples/acme_3statement_model.hemo` so the committed file is 100% canonical `.hemo 1` with coalesced ranges.
- Run `hemo.exe check examples/acme_3statement_model.hemo` -> must exit `0` with `diagnostics: 0`!
- Verify `BalanceSheet` Check row equals `0.0` (`"-"`) in every single year (`FY24A`–`FY30E`), and verify `CashFlow` Ending Cash matches `BalanceSheet` Cash in every linked year (`FY25A`–`FY30E`).

### 3. Walkthrough Guide (`examples/README.md`)
Write a concise 2-minute analyst demo walkthrough explaining:
- How to open the model (`.\Hemogrid.exe examples\acme_3statement_model.hemo` or `.\hemo.exe ui examples\acme_3statement_model.hemo`).
- Keyboard tour (`gt`/`gT` across all 5 tabs, `:freeze B6` on statements, editing an assumption on `Assumptions` and watching `BalanceSheet` stay tied at `-` and `DCF` Implied Share Price update live).
- Headless agent tour (`hemo check`, `hemo read --compact`, `hemo explain` tracing Implied Share Price across sheets).

### 4. Hygiene
- Strictly NO `"Excel"` naming and NO mouse/pointer references.
- Zero hardcoded derived numbers; zero `#REF!`, `#DIV/0!`, `#VALUE!`, `#NAME?`, `#NUM!`, `#N/A`, `#CIRC!` errors.

## Verification & Acceptance Criteria
- `hemo.exe check examples/acme_3statement_model.hemo` -> exit 0, `valid: true`, `sheets: 5`, `diagnostics: 0`.
- `hemo.exe read examples/acme_3statement_model.hemo --sheet BalanceSheet --range B20:H20 --compact` (or exact Check row) -> all 7 years `value: 0` / `display: "-"`.
- `hemo.exe explain examples/acme_3statement_model.hemo <ImpliedSharePriceCell> --sheet DCF` -> exit 0, traces cleanly across `DCF`, `IncomeStatement`, `BalanceSheet`, `Assumptions`.
- `blood.exe check`, `blood.exe lint`, `blood.exe test` -> 393 passed, 0 failed, 0 skipped (untouched).
- Append handoff entry with cell/formula counts, raw/gzip file size, and key financial metrics (FY25A/FY30E Revenue, EBITDA, Net Income, EV, Implied Share Price) to `HANDOFF_LOG.md`.
