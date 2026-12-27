# Task P17B: Head-to-Head System Performance, File-Size & Token Footprint Benchmark Suite

## Objective
Build and run `benchmarks/compare_spreadsheets.ps1` (plus a small Python `.xlsx` workbook generator `benchmarks/generate_xlsx_workbooks.py`) to run an **apples-to-apples, reproducible head-to-head benchmark** comparing **Hemogrid (release `hemo.exe`)** against local control baselines across W1–W4:
1. **Hemogrid (`hemo.exe` release `opt=3, lto=thin`)**
2. **Python `openpyxl` (`3.1.5`)** (the dominant LLM `.xlsx` toolchain: load, read, mutate, save — noting `openpyxl` cannot even recalculate formulas!)
3. **Local Desktop COM Spreadsheet** (registered on this Windows host: cold launch, open, full recalc, single-cell edit + recalc, save, close — measuring real wall time, CPU time, and peak RAM!)
4. **LibreOffice Calc (`soffice`)** (auto-detected; cleanly marked `"status": "skipped_not_installed"` when absent).

Also measure **File Size (raw & gzipped)**, **LLM Token Footprint** (`.hemo` vs. unzipped `.xlsx` XML payload), **Git Diff Cleanliness** (1-cell edit), and **Reliability / Crash / Stale-Cache Resistance** (Pillar 2 checks), and output a publication-ready Markdown + JSON report (`benchmarks/results/p17b_head_to_head.md` and `.json`)!

## Prerequisites
- Task `P17A` completed and verified.
- Release `hemo.exe` built (`scripts/build-windows.ps1 -Release`).
- `benchmarks/workbooks/w1..w4.hemo` generated via `benchmarks/generate_workbooks.ps1`.
- Python 3 + `openpyxl` installed on host.

## Allowed Files
- `benchmarks/generate_xlsx_workbooks.py` (new — generates exact `.xlsx` equivalents of W1–W4 from the same deterministic structure, plus measures unzipped XML byte/token counts)
- `benchmarks/compare_spreadsheets.ps1` (new — runs head-to-head system perf, file size, token footprint, diff cleanliness, and reliability checks; writes JSON + Markdown report)
- `benchmarks/README.md` (document how to run `compare_spreadsheets.ps1` and interpret results)
- `benchmarks/results/p17b_head_to_head.json` (generated report)
- `benchmarks/results/p17b_head_to_head.md` (generated Markdown comparison table)
- `.gitignore` (ignore generated `benchmarks/workbooks/*.xlsx` and temp copies)
- `HANDOFF_LOG.md`

Do NOT modify `src/`, `tests/`, or `docs/CONTRACTS.md` in this task.

## Requirements

### 1. Apples-to-Apples `.xlsx` Generator (`benchmarks/generate_xlsx_workbooks.py`)
- Generate `benchmarks/workbooks/w1_small_model.xlsx`, `w2_medium_model.xlsx`, `w3_large_dataset.xlsx`, and `w4_deep_chain.xlsx` matching the **exact** sheets, cells, formulas, and formatting of `benchmarks/generate_workbooks.ps1` (same row counts, formula counts, and cross-sheet structure).
- Also compute and emit JSON metadata per workbook:
  - `xlsx_bytes`: compressed `.xlsx` file size on disk
  - `xlsx_unzipped_xml_bytes`: total bytes of all `.xml` files inside the `.xlsx` ZIP archive (`xl/worksheets/*.xml`, `xl/sharedStrings.xml`, `xl/styles.xml`, etc.) — what an agent/tool actually has to parse!
  - `hemo_raw_bytes` & `hemo_gzip_bytes` (after canonical `hemo format` coalescing!)
  - **Estimated LLM Token Footprint** (`chars / 4` deterministic approximation, plus exact byte count): `.hemo` raw vs. `.xlsx` unzipped XML vs. `hemo read --compact` JSON on a 50-row slice.
  - **1-Cell Git Diff Cleanliness:** Modify 1 formula cell (`A1` or `B2`) in both `.hemo` and `.xlsx`; report diff lines (`1 line` text diff for `.hemo` vs. `binary / N XML lines` for `.xlsx`).

### 2. Head-to-Head Benchmark Runner (`benchmarks/compare_spreadsheets.ps1`)
Parameters:
- `-Iterations` (default `3`, with 1 warmup run; report median)
- `-Workbooks` (default all `w1..w4`)
- `-SkipCom` (optional switch if running headless without COM)
- `-ComProgId` (optional string defaulting to the registered Windows spreadsheet COM ProgID; auto-skips cleanly if not registered)
- `-OutJson` (default `benchmarks/results/p17b_head_to_head.json`)
- `-OutMd` (default `benchmarks/results/p17b_head_to_head.md`)

For each workbook `W1`–`W4`, measure (Wall ms, CPU ms, Peak Working Set MB):
1. **Hemogrid (`hemo.exe`):**
   - Cold load + full recalc (`hemo.exe check`)
   - Cold load + single-cell edit + recalc + atomic save (`hemo.exe mutate <temp> --cmd "set A1 999"`)
2. **Python `openpyxl` (`load_workbook` + read + mutate + save):**
   - Measure in an isolated Python child process so wall time, CPU time, and `PeakWorkingSet64` are measured identically to `hemo.exe`!
   - Explicitly flag in the report: `"recalculates_formulas": false` (since `openpyxl` leaves formula caches stale/blank!).
3. **Desktop COM Baseline (when registered and not `-SkipCom`):**
   - Launch isolated COM instance with `Visible = $false`, `DisplayAlerts = $false`, measure:
     - Cold boot + open + full calculate (`CalculateFull`)
     - Single-cell edit + recalculate + save
     - Peak Working Set MB of the COM host process
   - **CRITICAL CLEANUP:** Always `Workbook.Close($false)`, `App.Quit()`, `ReleaseComObject`, and verify **0 orphan COM processes** remain after the script exits (track pre-existing PIDs before starting, same pattern as `run_winapp_tests.ps1`!).
   - Timeout guard (e.g., 120s per op) so a slow W3/W4 run never hangs.
4. **Pillar 2 Reliability Verification Matrix (automated mini-suite in `compare_spreadsheets.ps1`):**
   - Run 4 concrete Hemogrid reliability checks and record pass/fail in the report:
     1. **Revision conflict protection:** External edit between reads -> `hemo mutate` exits `3` (`E_REVISION_CONFLICT`) leaving file intact.
     2. **Malformed formula rejection:** `hemo mutate --cmd "set A1 =SUM("` exits `1` (`E_FORMULA_SYNTAX`) leaving prior valid file intact.
     3. **Deep cycle safety:** 5,000-cell cycle (`w4` closed into cycle) -> exits `1` (`E_CIRCULAR_REF`), 0 crashes, clean recovery when broken.
     4. **Zero stale cache:** External edit to input cell -> immediate `hemo read` reflects updated dependent formula value (`0` stale reads).

### 3. Markdown & JSON Report (`benchmarks/results/p17b_head_to_head.md` & `.json`)
Generate a clear, honest Markdown report containing:
- Hardware & toolchain summary (CPU, cores, OS, `blood 0.0.19 release opt=3 lto=thin`, Python/openpyxl version, COM baseline status).
- **Table 1: Cold Load + Full Recalc** (Wall ms, CPU ms, Peak RAM MB — Hemogrid vs. `openpyxl` [no recalc] vs. Desktop COM).
- **Table 2: Single-Cell Edit + Recalc + Save** (Wall ms, Peak RAM MB).
- **Table 3: File Size, XML Bloat & LLM Token Footprint** (`.hemo` raw/gzip vs. `.xlsx` zip/unzipped XML, plus 1-cell diff lines).
- **Table 4: Pillar 2 Reliability Matrix** (all 4 checks).

### 4. Hygiene
- Keep all script/file/variable names neutral (`compare_spreadsheets.ps1`, `xlsx_com`, `openpyxl`, `hemogrid`); zero mouse/pointer code; Windows PowerShell 5.1 compatible.

## Evaluation & Verification Criteria
1. Run `python benchmarks/generate_xlsx_workbooks.py` -> generates all 4 `.xlsx` workbooks cleanly.
2. Run `powershell -ExecutionPolicy Bypass -File benchmarks/compare_spreadsheets.ps1 -Iterations 3` -> exit 0, writes valid `benchmarks/results/p17b_head_to_head.json` and `benchmarks/results/p17b_head_to_head.md`, 0 orphan processes left behind!
3. All 4 Pillar 2 reliability checks pass (`4/4`).
4. `blood.exe check`, `blood.exe lint`, `blood.exe test` -> 370 passed, 0 failed, 0 skipped (untouched).
5. Include the key summary tables from `p17b_head_to_head.md` in `HANDOFF_LOG.md`.
