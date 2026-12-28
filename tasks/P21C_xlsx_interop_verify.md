# Task P21C: Cross-Tool `.xlsx` Interop Verification (`openpyxl` + Desktop COM) & Cheat-Sheet Update

## Objective
Prove that Hemogrid's native pure-Blood `.grid -> .xlsx` exporter produces **100% standards-compliant, corruption-free `.xlsx` deliverables** by validating `hemo.exe export-xlsx examples/acme_3statement_model.grid <out.xlsx>` against BOTH **`openpyxl 3.1.5`** AND the **local Windows Desktop COM spreadsheet engine**, and updating `shortcuts.html` and `examples/README.md`.

## Prerequisites
- Tasks `P21A` and `P21B` completed and verified (`blood.exe check`, `lint`, `test` all pass; release `hemo.exe` built).
- Python 3 + `openpyxl 3.1.5` and local Windows Desktop COM available on host.

## Allowed Files
- `examples/verify_xlsx_export.py` (new — automated cross-tool `.xlsx` interop verification script)
- `examples/README.md` (document one-way `hemo export-xlsx` deliverable export and `verify_xlsx_export.py`)
- `shortcuts.html` (update command count `35 -> 36`, add `:export-xlsx <xlsx>` and `hemo export-xlsx`)
- `HANDOFF_LOG.md`

Do NOT modify `src/`, `tests/`, or `docs/CONTRACTS.md` (unless a genuine OOXML compatibility bug is discovered during COM/openpyxl validation — if a bug is found, report it clearly or coordinate a targeted fix!).

## Requirements

### 1. Automated Cross-Tool `.xlsx` Interop Verifier (`examples/verify_xlsx_export.py`)
Write a clean Python 3 script that takes an optional `--grid` path (default `examples/acme_3statement_model.grid`) and `--skip-com` flag, and performs four rigorous verification stages on a temp `.xlsx` file (cleaning up temps in `finally`):

1. **Native Export Performance:**
   - Runs `hemo.exe export-xlsx <grid> <temp.xlsx>`, asserts exit `0`, parses stdout JSON (`sheets == 5`, `cells == 645`, `formulas == 440`), and records exact export wall time (ms) and output `.xlsx` file size (bytes).
2. **`openpyxl` Structural, Formula, Cache & SEC Style Audit:**
   - Opens `<temp.xlsx>` with `openpyxl.load_workbook(..., data_only=False)` AND `data_only=True`:
     - Asserts all 5 sheet names match `["Assumptions", "IncomeStatement", "BalanceSheet", "CashFlow", "DCF"]`.
     - Asserts **zero missing cached values** on all 440 formula cells in `data_only=True`!
     - Asserts **zero error values** (`#REF!`, `#NAME?`, `#VALUE!`, `#DIV/0!`, `#NUM!`, `#N/A`) across all 5 sheets.
     - Asserts key cached values match Hemogrid exactly (`BalanceSheet!B28:H28 == 0.0`, `DCF!B21 ≈ 918309.11`, `DCF!B24 ≈ 972073.11`, `DCF!B26 ≈ 97.2073`, `IncomeStatement!B24:H24` Net Income).
     - Asserts **OOXML formula translations**:
       - `DIV(...)` margin formulas on `IncomeStatement` exported as `=IFERROR((...)/(...),0)` (no raw `DIV(` left!).
       - `XLOOKUP(...)` formulas on `DCF` exported with `_xlfn.XLOOKUP(`.
     - Asserts **SEC & Wall Street formatting survived intact**:
       - `IncomeStatement!A1:H1` has `alignment.horizontal == "centerContinuous"` and **zero merged cell ranges** (`ws.merged_cells.ranges` is empty on all 5 sheets!).
       - `IncomeStatement!B24` and `DCF!B26` have `border.bottom.style == "double"` and `border.top.style == "thin"`.
       - `IncomeStatement!B9` (Gross Profit) has `border.top.style == "thin"` and `border.bottom.style == "thin"`.
       - `IncomeStatement!A12` (R&D) has `alignment.indent == 1`.
       - `IncomeStatement!B6` has accounting number format (`$` + `(` + `-`), `IncomeStatement!B5` has date format (`mmm-yy`).
3. **Live Windows Desktop COM Recalculation Parity (unless `--skip-com`):**
   - Opens `<temp.xlsx>` in an isolated Desktop COM instance (`Visible = False`, `DisplayAlerts = False`, registry-derived ProgID), runs `CalculateFullRebuild()`, saves to `<recalc.xlsx>`, closes cleanly, and verifies **0 orphan COM processes**!
   - Re-opens `<recalc.xlsx>` with `openpyxl(data_only=True)` and asserts:
     - **0 formula errors** (`#NAME?`, `#REF!`, `#VALUE!`, `#DIV/0!`, `#NUM!`, `#N/A`) across all 5 sheets after full desktop recalculation!
     - **Exact numeric parity** (`abs(com_val - hemo_val) < 1e-4`) between Hemogrid and Desktop COM on every single numeric cell across all 5 sheets (all 645 cells, including `BalanceSheet!B28:H28 == 0`, `DCF!B21` EV, `DCF!B26` Implied Share Price, all 25 sensitivity grid cells, and `XLOOKUP` KPIs)!
4. Prints a crisp PASS/FAIL summary table with export time (ms), `.xlsx` size (KB), cells/formulas verified, and max numeric diff between Hemogrid and Desktop COM (`0.000000`).

### 2. Update `shortcuts.html` & `examples/README.md`
- Update `shortcuts.html`: command count `35 -> 36`, add `:export-xlsx <xlsx>` (plus `Ctrl+B` note) and `hemo export-xlsx <f> <xlsx>` in the Headless CLI card.
- Update `examples/README.md`: add a short "Export to `.xlsx` Deliverable" section showing `hemo.exe export-xlsx examples/acme_3statement_model.grid acme_model.xlsx` and `python examples/verify_xlsx_export.py`.

### 3. Hygiene
- Neutral naming (`verify_xlsx_export.py`, `xlsx`, `desktop_com`, `openpyxl`); strictly NO mouse/pointer code and NO forbidden product naming in script/variable names.

## Verification & Acceptance Criteria
- `python examples/verify_xlsx_export.py` -> exit 0, **100% PASS** across native export, `openpyxl` audit, and Desktop COM full recalculation parity, with **0 orphan COM processes**!
- `blood.exe check`, `blood.exe lint`, `blood.exe test` -> all pass, 0 failed, 0 skipped.
- Record export wall time (ms), `.xlsx` size (KB), max numeric diff vs Desktop COM, and style/formula audit results in `HANDOFF_LOG.md`.
