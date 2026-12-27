# Hemogrid Head-to-Head System Performance & File-Size Benchmark (P17B)

Generated: 2026-12-27T17:00:33.1173632Z

## Hardware & Toolchain

- **CPU:** AMD Ryzen 7 3700X 8-Core Processor (16 logical cores)
- **OS:** Microsoft Windows 10 Home 10.0.19045 (AMD64), 16295 MB RAM
- **Hemogrid:** `hemo.exe` build mode `release (opt=3, lto=thin)`, Blood `blood 0.0.19 (#5feb3a7a, store vintage #c0ae8ad1)`
- **Python / openpyxl:** Python 3.14.3, openpyxl 3.1.5 (does **not** recalculate formulas)
- **Desktop COM baseline:** available via `Excel.Application` (host `EXCEL`)
- **LibreOffice Calc:** skipped_not_installed
- **Iterations:** 3 timed runs + 1 warmup per operation, median reported; timeout guard 120 s per op

## Table 1: Cold Load + Full Recalc

| Workbook | Baseline | Wall ms (median) | CPU ms (median) | Peak RAM MB (median) | Status / Notes |
|---|---|---:|---:|---:|---|
| w1_small_model | Hemogrid `hemo check` (release, full recalc) | 30.7 | 0.0 | 7.6 | ok |
| w1_small_model | openpyxl load + read (**no recalc**) | 471.8 | 328.1 | 40.0 | ok; recalculates_formulas=false |
| w1_small_model | Desktop COM open + CalculateFull | 1258.3 | 2562.5 | 176.4 | ok |
| w2_medium_model | Hemogrid `hemo check` (release, full recalc) | 61.6 | 31.3 | 14.2 | ok |
| w2_medium_model | openpyxl load + read (**no recalc**) | 527.5 | 406.3 | 43.9 | ok; recalculates_formulas=false |
| w2_medium_model | Desktop COM open + CalculateFull | 1275.2 | 2890.6 | 175.7 | ok |
| w3_large_dataset | Hemogrid `hemo check` (release, full recalc) | 619.5 | 593.8 | 129.8 | ok |
| w3_large_dataset | openpyxl load + read (**no recalc**) | 1495.7 | 1390.6 | 82.2 | ok; recalculates_formulas=false |
| w3_large_dataset | Desktop COM open + CalculateFull | 1518.5 | 3234.4 | 179.6 | ok |
| w4_deep_chain | Hemogrid `hemo check` (release, full recalc) | 108.8 | 93.8 | 37.7 | ok |
| w4_deep_chain | openpyxl load + read (**no recalc**) | 497.9 | 421.9 | 42.1 | ok; recalculates_formulas=false |
| w4_deep_chain | Desktop COM open + CalculateFull | 1280.2 | 2859.4 | 175.2 | ok |

## Table 2: Single-Cell Edit + Recalc + Save

| Workbook | Baseline | Wall ms (median) | CPU ms (median) | Peak RAM MB (median) | Status / Notes |
|---|---|---:|---:|---:|---|
| w1_small_model | Hemogrid `hemo mutate --cmd "set A1 999"` | 44.9 | 0.0 | 7.9 | ok |
| w1_small_model | openpyxl load + set A1=999 + save (**no recalc**) | 495.6 | 359.4 | 40.5 | ok; recalculates_formulas=false |
| w1_small_model | Desktop COM set A1=999 + CalculateFull + save | 1282.2 | 2703.1 | 172.7 | ok |
| w2_medium_model | Hemogrid `hemo mutate --cmd "set A1 999"` | 73.7 | 46.9 | 14.8 | ok |
| w2_medium_model | openpyxl load + set A1=999 + save (**no recalc**) | 640.8 | 515.6 | 44.8 | ok; recalculates_formulas=false |
| w2_medium_model | Desktop COM set A1=999 + CalculateFull + save | 1309.6 | 2812.5 | 173.9 | ok |
| w3_large_dataset | Hemogrid `hemo mutate --cmd "set A1 999"` | 650.3 | 609.4 | 130.0 | ok |
| w3_large_dataset | openpyxl load + set A1=999 + save (**no recalc**) | 2208.7 | 2046.9 | 92.7 | ok; recalculates_formulas=false |
| w3_large_dataset | Desktop COM set A1=999 + CalculateFull + save | 1634.6 | 3796.9 | 176.5 | ok |
| w4_deep_chain | Hemogrid `hemo mutate --cmd "set A1 999"` | 201.7 | 187.5 | 37.9 | ok |
| w4_deep_chain | openpyxl load + set A1=999 + save (**no recalc**) | 546.5 | 453.1 | 43.7 | ok; recalculates_formulas=false |
| w4_deep_chain | Desktop COM set A1=999 + CalculateFull + save | 1304.1 | 2843.7 | 172.4 | ok |

## Table 3: File Size, XML Bloat & LLM Token Footprint

| Workbook | .hemo raw KB | .hemo gzip KB | .xlsx zip KB | .xlsx unzipped XML KB | XML / .hemo raw | Tokens .hemo raw | Tokens .xlsx XML | Tokens `read --compact` 50-row slice | 1-cell diff (.hemo vs .xlsx) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---|
| w1_small_model | 30.4 | 5.8 | 12.8 | 73.2 | 2.41x | 7788 (31150 B) | 18751 (75005 B) | 3096 (12382 B) | .hemo 1 line changed (+1/-1); .xlsx binary (git); 2 lines changed (+2/-2) across 2 entries |
| w2_medium_model | 274.7 | 48.3 | 63.8 | 498.7 | 1.82x | 70335 (281340 B) | 127673 (510692 B) | 3170 (12682 B) | .hemo 1 line changed (+1/-1); .xlsx binary (git); 2 lines changed (+2/-2) across 2 entries |
| w3_large_dataset | 2147.3 | 409.2 | 540.6 | 4487.3 | 2.09x | 549706 (2198826 B) | 1148750 (4594999 B) | 2572 (10290 B) | .hemo 1 line changed (+1/-1); .xlsx binary (git); 3 lines changed (+3/-3) across 3 entries |
| w4_deep_chain | 130.8 | 25.3 | 35.9 | 303.7 | 2.32x | 33485 (133939 B) | 77737 (310947 B) | 1842 (7368 B) | .hemo 1 line changed (+1/-1); .xlsx binary (git); 2 lines changed (+2/-2) across 2 entries |

Token estimates use `round(chars / 4)` with exact byte counts in parentheses. `.hemo` sizes/tokens are measured after canonical `hemo format` coalescing on a temp copy. The 50-row `hemo read --compact` slice uses the workbook's first sheet and its used column range (`A1:C50` for W1, `A1:D50` for W2/W3, `A1:B50` for W4).

## Table 4: Pillar 2 Reliability Matrix

| # | Reliability check | Expected | Observed | Result |
|---:|---|---|---|---|
| 1 | Revision conflict protection | exit 3 (E_REVISION_CONFLICT), file intact | exit 3, codes=[E_REVISION_CONFLICT], file_unchanged=True, valid_after=True (attempts=1) | PASS |
| 2 | Malformed formula rejection | exit 1 (E_FORMULA_SYNTAX), prior valid file intact | exit 1, codes=[E_FORMULA_SYNTAX], file_unchanged=True, valid_after=True | PASS |
| 3 | Deep cycle safety | exit 1 (E_CIRCULAR_REF), 0 crashes, clean recovery | check exit 1, E_CIRCULAR_REF count=5001, crashed=False, recovery mutate exit 0, re-check exit 0 | PASS |
| 4 | Zero stale cache | Immediate hemo read reflects updated dependent value (0 stale reads) | before=0.0155, expected=0.0971666666666666, observed=0.0971666666666666, stale_reads=0 | PASS |

**Reliability result: 4/4 passed.**

## Process Hygiene & Notes

- Orphan process check (`hemogrid_cli`, `hemogrid_ui`, `xlsx_com_host`): pre-existing tracked PIDs remain untouched; lingering COM hosts cleaned during COM cleanup: 1; killed at final check: 0; **remaining: 0**.
- `openpyxl` cannot recalculate formulas. Its cold-load and mutate+save rows are reported honestly with `recalculates_formulas: false`; formula values remain strings / uncached unless a separate calculation engine is invoked.
- Desktop COM cold operations open the workbook read-only and call `CalculateFull`; edit operations use a fresh temp copy, set `A1 = 999`, call `CalculateFull`, and save. Wall time is measured inside the isolated driver from COM activation through workbook close; CPU combines driver + COM host CPU; Peak RAM is the larger of the two processes' peak working sets.
- Every COM run snapshots pre-existing COM host processes and quits/releases the COM object; any surviving process started by the benchmark is terminated and counted.
- LibreOffice Calc baseline: `skipped_not_installed` (soffice not installed or not on PATH).
- 1-cell `.hemo` diff changes one formula line (e.g., `Assumptions!B123`, `Drivers!B2`, `Data!D2` or `Sheet1!A2`) in the canonical text. The matching `.xlsx` edit is performed via openpyxl load/save, which regenerates the archive; git treats the compressed file as binary, while the decompressed XML diff reflects the touched worksheet plus document metadata.

## Raw JSON

Full structured results: `p17b_head_to_head.json` (schema_version 1).
