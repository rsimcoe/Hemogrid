# ACME Corporation: Linked 3-Statement Model & DCF Demo

`examples/acme_3statement_model.grid` is a complete, investment-grade 5-sheet financial model for a fictional enterprise software company (**ACME CORPORATION**). Every derived figure is a live formula; the Balance Sheet ties out to `0.0` (`-`) in all seven years, and changing an input on `Assumptions` flows through all five sheets while the Balance Sheet stays balanced.

- **Sheets:** `Assumptions`, `IncomeStatement`, `BalanceSheet`, `CashFlow`, `DCF`
- **Horizon:** 7 years: `FY24A`, `FY25A` (Actuals) and `FY26E`–`FY30E` (Forecast)
- **Units:** `$` thousands, except per-share data
- **Size:** 645 populated cells, 440 formulas, 0 diagnostics, 0 errors
- **Formatting:** SEC-style 3-line centered headers, `Actuals`/`Forecast` column banners, `date:my` period headers, `accounting:0` on first/total rows, `comma:0` body rows, `percent:1` + `italic` on margins and growth via `DIV()`, `indent:1` sub-lines, `border:subtotal` subtotals, `border:total` double-underlined totals, blue inputs (`fg:#60A5FA`), green cross-sheet links (`fg:#34D399`), and default-colored same-sheet formulas.

## Key Cell Map

| Sheet | Area | Addresses | Notes |
|---|---|---|---|
| `Assumptions` | Revenue growth (`FY26E`–`FY30E`) | `B6:B10` | 18.0%, 16.0%, 14.0%, 12.0%, 10.0% |
| `Assumptions` | Margin & cost drivers | `B13:B18` | COGS 28%, R&D 18%, S&M 22%, G&A 10%, D&A 5%, CapEx 6% |
| `Assumptions` | Working capital drivers | `B21:B24` | AR 14% revenue, Prepaid 3% revenue, AP 15% COGS, Accrued 12% OpEx |
| `Assumptions` | Tax, debt & share data | `B27:B31` | Tax 24%, interest 6%, repayment 5,000, shares 10,000, FY24A beginning debt 65,000 |
| `Assumptions` | Valuation drivers | `B34:B36` | WACC 10.0%, terminal growth 3.0%, base period end date `=DATE(2024,12,31)` |
| `IncomeStatement` | Revenue / EBITDA / Net Income | `B6:H6`, `B16:H16`, `B24:H24` | `FY24A` in `B` through `FY30E` in `H` |
| `IncomeStatement` | Diluted EPS ($) | `B26:H26` | `=DIV(NetIncome, Shares)` |
| `BalanceSheet` | Cash & equivalents | `B8:H8` | `B8` is the FY24A input; `C8:H8` link to `CashFlow!C25:H25` |
| `BalanceSheet` | **Balance Sheet Check** | `B28:H28` | `=ROUND(TotalAssets - TotalLE, 4)`, displays `-` in all 7 years |
| `CashFlow` | Statement columns | `C:H` | `C` = FY25A Actual, `D:H` = FY26E–FY30E Forecast |
| `CashFlow` | Ending Cash | `C25:H25` | `C25` drives `BalanceSheet!C8`, and in turn `D25` drives `D8`, through `H25`/`H8` |
| `DCF` | Unlevered FCF schedule | `D13:H13` | FY26E–FY30E; Discount Factor `D14:H14`, PV of UFCF `D15:H15` |
| `DCF` | Valuation bridge | `B18:B26` | `B21` Implied Enterprise Value, `B24` Implied Equity Value, `B26` **Implied Share Price ($)** |
| `DCF` | 5×5 Sensitivity Grid | `C30:G34` | WACC axis `C29:G29` (8%–12%), Terminal Growth axis `B30:B34` (2%–4%) |
| `DCF` | Executive KPI Lookup | `A37:G41` | `XLOOKUP`/`INDEX+MATCH` FY25A–FY30E Revenue, EBITDA, Net Income, plus current Implied Share Price at `B41` |

## Baseline Results

| Metric | FY25A | FY30E |
|---|---:|---:|
| Revenue | $350,000 | $672,858 |
| EBITDA | 75,000 | 148,029 |
| Net Income | $40,964 | $85,337 |
| Diluted EPS | $4.10 | $8.53 |

- **Balance Sheet Check (`BalanceSheet!B28:H28`):** `-` (value `0.0`) in every year FY24A–FY30E.
- **Implied Enterprise Value (`DCF!B21`):** $918,309
- **Implied Equity Value (`DCF!B24`):** $972,073
- **Implied Share Price (`DCF!B26`):** $97.21 (the center of the sensitivity grid, `DCF!E32` at 10.0% WACC / 3.0% growth, matches this value)
- **Sensitivity range:** $70.54 (12% WACC, 2% growth) to $163.60 (8% WACC, 4% growth)

## 2-Minute Analyst Walkthrough

### Open the Model

```powershell
.\Hemogrid.exe examples\acme_3statement_model.grid
# or
.\hemo.exe ui examples\acme_3statement_model.grid
```

The workbook opens on `Assumptions` with the active cell at `A1`.

### Keyboard Tour

1. **Cycle all five sheets:** press `gt` to move to the next sheet (`Assumptions` → `IncomeStatement` → `BalanceSheet` → `CashFlow` → `DCF` → `Assumptions`) and `gT` to move back. Each sheet remembers its own active cell.
2. **Freeze headers on a statement:** on `IncomeStatement`, `BalanceSheet` or `CashFlow`, run `:freeze B6` (Command mode: `:`, type `freeze B6`, `Enter`). Rows 1–5 and column A stay pinned while the grid scrolls. `:unfreeze` clears the freeze.
3. **Read the Balance Sheet check:** press `gT`/`gt` to reach `BalanceSheet`, `:goto B28` (or navigate to row 28), and confirm row 28 shows `-` across `B:H`.
4. **Change an assumption and watch the model update:**
   - Press `gT` until you are back on `Assumptions`.
   - `:goto B34` (WACC), press `i` (or `Enter`) to enter Insert mode, change `0.1` to `0.12`, then press `Esc` to commit.
   - Press `gt` three times to reach `DCF`: `B26` Implied Share Price drops from `$97.21` to `$75.91` (the 12% WACC / 3% growth cell `G32` of the sensitivity grid).
   - Press `gT` back to `BalanceSheet`: `B28:H28` still shows `-` in all seven years.
   - Press `u` to undo and restore `$97.21`.
5. **Stress a margin for zero revenue (optional):** on `Assumptions`, `:goto B6`, press `i`, change FY26E revenue growth from `0.18` to `-1`, press `Esc`. FY26E revenue becomes `0`, every margin row still shows `0.0%` (no `#DIV/0!`), and the Balance Sheet check stays `-`. Press `u` to undo.

Tip: the other tabs use the same keyboard-only controls: `hjkl` or arrows move, `gg` jumps to `A1`, `:goto <A1>` jumps to any cell, `:sheet-next`/`:sheet-prev` switch sheets, and `:help` lists commands.

### Headless Agent Tour

All commands run from the repository root and emit versioned JSON on stdout with diagnostics on stderr:

```powershell
# 1. Validate the workbook: valid=true, sheets=5, diagnostics=0 (exit 0)
.\hemo.exe check examples\acme_3statement_model.grid

# 2. Confirm the Balance Sheet ties out: every year display "-" and value 0
.\hemo.exe read examples\acme_3statement_model.grid --sheet BalanceSheet --range B28:H28 --compact

# 3. Read the valuation bridge: EV $918,309, Equity $972,073, Implied Share Price $97.21
.\hemo.exe read examples\acme_3statement_model.grid --sheet DCF --range B18:B26 --compact

# 4. Trace Implied Share Price precedents across all five sheets (180 steps, not truncated)
.\hemo.exe explain examples\acme_3statement_model.grid B26 --sheet DCF

# 5. Read the full Income Statement (Revenue, EBITDA, Net Income, Diluted EPS)
.\hemo.exe read examples\acme_3statement_model.grid --sheet IncomeStatement --range B6:H26 --compact

# 6. Inspect the 5x5 sensitivity table
.\hemo.exe read examples\acme_3statement_model.grid --sheet DCF --range C30:G34 --compact

# 7. Inspect the Executive KPI lookup block
.\hemo.exe read examples\acme_3statement_model.grid --sheet DCF --range A37:G41 --compact
```

## Export to `.xlsx` Deliverable

Hemogrid exports one-way, standards-compliant OOXML `.xlsx` deliverables preserving all sheets, live formulas with cached values, SEC/Wall Street styles and layout (XLSX import is not supported):

```powershell
.\hemo.exe export-xlsx examples\acme_3statement_model.grid acme_model.xlsx
python examples\verify_xlsx_export.py
```

`examples/verify_xlsx_export.py` runs a four-stage cross-tool interop audit of the default model (override with `--grid <path>`, skip Desktop COM with `--skip-com`): native export timing and size, an `openpyxl 3.1.5` structural/formula/cache/style audit, live Windows Desktop COM `CalculateFullRebuild()` recalculation parity on every populated cell, and a PASS/FAIL summary table (exit `0` only on 100% PASS, zero orphan COM processes, temp files cleaned up in `finally`).

## Verification & Screenshots

### Automated Integrity & Sensitivity Verification

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File examples\verify_demo.ps1
```

`examples/verify_demo.ps1` drives the built `hemo.exe` from the repository root and exits `0` only when every check passes (the committed workbook is never modified):

1. **Clean check & file metrics:** runs `hemo check` (exit 0, 5 sheets, 0 diagnostics), reports populated cells (645), formulas (440), per-sheet cell/formula/error counts, raw size (29,708 bytes), gzipped size (~6.5 KB) and cold-load `check` wall time in milliseconds.
2. **Baseline tie-out:** confirms `BalanceSheet!B28:H28` is `0.0` displaying `-` in all seven years, reads the DCF bridge (`B21` Enterprise Value `$918,309`, `B24` Equity Value `$972,073`, `B26` Implied Share Price `$97.21`), confirms all 25 cells of the 5x5 sensitivity grid `DCF!C30:G34` are positive with zero errors, and runs `hemo explain` on `IncomeStatement!B24` (Net Income) and `DCF!B26` (Implied Share Price) to confirm zero exit and multi-sheet precedent tracing (180 steps across all five sheets for `B26`).
3. **Live sensitivity stress tests on isolated temp copies:**
   - **Stress 1 (Upside Growth):** `Assumptions!B6:B10` revenue growth increased by +2.0% each (`0.20`, `0.18`, `0.16`, `0.14`, `0.12`) -> `check` exit 0, Balance Sheet Check stays `0` in all seven years, Implied Share Price rises `$97.21` -> `$103.79`.
   - **Stress 2 (Higher WACC):** `Assumptions!B34` WACC raised from `10.0%` to `12.0%` -> `check` exit 0, Balance Sheet Check stays `0`, Implied Share Price falls `$97.21` -> `$75.91`.
   - **Stress 3 (Zero-Revenue `DIV()` Resilience):** `Assumptions!B6` set to `-1` so FY26E Revenue becomes `0` -> `check` exit 0, zero error values across the Income Statement, forecast margins stay `0.0%` (no `#DIV/0!`), Balance Sheet Check stays `0`.

The script prints a PASS/FAIL table for all 22 checks, cleans up its temp copies, verifies the committed workbook SHA-256 is unchanged, and exits non-zero if any check fails.

### 5-Sheet Visual Screenshot Capture

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File examples\capture_demo_screenshots.ps1
```

`examples/capture_demo_screenshots.ps1` is a keyboard-only script that reuses `tests/winapp/HemogridWinApp.psm1` and requires the `winapp` CLI (same setup as the WinApp tests). It opens `examples\acme_3statement_model.grid` in the native UI on `Assumptions` (sheet 0), cycles the five sheets with `gt`, and writes:

- `tests/winapp/artifacts/demo-<timestamp>/01-assumptions.png`
- `tests/winapp/artifacts/demo-<timestamp>/02-income-statement.png`
- `tests/winapp/artifacts/demo-<timestamp>/03-balance-sheet.png`
- `tests/winapp/artifacts/demo-<timestamp>/04-cash-flow.png`
- `tests/winapp/artifacts/demo-<timestamp>/05-dcf.png`

The artifacts directory is gitignored. The script verifies that all five sheets render distinct grid states, that one more `gt` wraps back to `Assumptions`, and stops the session in a `finally` block with zero orphan `hemo.exe` processes. When invoked from a non-interactive shell, launch it through a visible PowerShell host so the UI window keeps foreground focus: `Start-Process powershell.exe -WindowStyle Normal -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','examples\capture_demo_screenshots.ps1'`.

Column widths on `IncomeStatement`, `BalanceSheet` and `DCF` (`B:H` = 13) are sized so all statement columns through the final forecast year are fully visible in the default window without clipping headers or numbers.
