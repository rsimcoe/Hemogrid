# Task P13A: Baseline Performance Benchmark Harness & Release Build Pipeline

## Objective
Establish a repeatable, automated local performance benchmark harness (`benchmarks/`) and add an optimized release build mode (`--release --opt 3 --lto thin`) to `scripts/build-windows.ps1` **before** any engine optimizations begin.

This captures our honest pre-optimization baseline (wall time, CPU time, peak RAM, and `.hemo` file size raw & gzipped) so Tasks `P13B`–`P13D` can prove exact, measured speedups and memory reductions.

## Prerequisites
- Existing build and tests pass (`blood.exe check`, `blood.exe lint`, `blood.exe test`).
- Windows PowerShell 5.1 available (`scripts/build-windows.ps1` works).

## Allowed Files
- `scripts/build-windows.ps1`
- `benchmarks/generate_workbooks.ps1` (new)
- `benchmarks/run_perf.ps1` (new)
- `benchmarks/README.md` (new)
- `.gitignore` (ignore generated `benchmarks/workbooks/` and `benchmarks/results/*.tmp` if needed, while allowing committed summary JSON or keeping results reproducible)
- `HANDOFF_LOG.md`

Do NOT modify `src/` or `tests/` in this task.

## Requirements

### 1. Optimized Release Build Flag (`scripts/build-windows.ps1`)
- Add an optional `-Release` switch to `scripts/build-windows.ps1`:
  - When `-Release` is passed, compile `hemo.exe` with:
    ```powershell
    & $bloodExe build cli.main -o hemo.exe --release --opt 3 --lto thin
    ```
  - When `-Release` is omitted, preserve the existing default build command (`build cli.main -o hemo.exe`) so developer workflows remain fast and unchanged.
  - Print clearly whether `hemo.exe` was built in `dev` or `release (opt=3, lto=thin)` mode.

### 2. Deterministic Synthetic Workbook Generator (`benchmarks/generate_workbooks.ps1`)
Create a PowerShell 5.1 script (using fast .NET `System.IO.StreamWriter` with UTF-8 no-BOM and LF `\n` endings so generating 100k rows takes < 2 seconds) that deterministically generates four valid `.hemo 1` benchmark workbooks under `benchmarks/workbooks/`:

1. **`w1_small_model.hemo`** (~1,000 populated cells, ~300 formulas, 3 sheets: `Assumptions`, `Revenue`, `Summary`):
   - Simulates a clean 12-month financial model with cross-sheet references, `SUM`, `AVERAGE`, `IF`, `ROUND`, currency/percent formats, and column widths.
2. **`w2_medium_model.hemo`** (~10,000 populated cells, ~2,500 formulas, 4 sheets: `Assumptions`, `Drivers`, `PnL`, `Rollup`):
   - Mix of direct cell formulas, 500+ range formulas (`SUM`, `SUMIF`, `COUNTIF`, `AVERAGE`), cross-sheet references, and per-cell currency/percent formatting.
3. **`w3_large_dataset.hemo`** (~25,000 populated rows x 4 columns = 100,000 cells + 250 range rollup formulas over `A2:D25001`, 2 sheets: `Data`, `Summary`):
   - `Data` sheet: 25,000 rows (`Col A` = category text `"Cat01"`..`"Cat20"`, `Col B` = number, `Col C` = number, `Col D` = formula `=B<r>*C<r>` or number — include at least 200 `SUM`/`SUMIF`/`COUNTIF`/`VLOOKUP` rollup formulas on `Summary` referencing `Data!A2:D25001`).
   - Also support a `-Scale` parameter (default `1`, e.g. `-Scale 0.25` for quick smoke runs during development).
4. **`w4_deep_chain.hemo`** (5,000-formula dependency chain + 200 range subscriptions on `Sheet1`):
   - `A1: number 1`, `A2..A5001: formula "=A<r-1>+1"`, plus `B1..B200: formula "=SUM(A1:A5001)"`.
   - Specifically stresses topological sort, deep non-recursive traversal, and range-subscription fanout.

### 3. Benchmark Runner (`benchmarks/run_perf.ps1`)
Create a PowerShell 5.1 script with parameters:
- `-ExePath` (default `.\hemo.exe`)
- `-Iterations` (default `3`, minimum `1`; use 1 warmup run + N timed runs and report median & min)
- `-Workbooks` (optional filter, default all four `w1..w4`)
- `-OutJson` (default `benchmarks/results/latest.json`)
- `-Label` (default `"baseline"`)
- `-TimeoutSeconds` (default `120` per invocation so a slow pre-optimization workload records `"timed_out": true` cleanly instead of hanging forever!)

For each workbook, measure via `System.Diagnostics.Process` (capturing `ExitCode`, wall time via `Stopwatch`, `TotalProcessorTime.TotalMilliseconds` for CPU time, and `PeakWorkingSet64` polled during execution or read before close for peak RAM in MB):
1. **File metrics:**
   - `file_bytes`: raw `.hemo` size on disk
   - `gzip_bytes`: in-memory `System.IO.Compression.GZipStream` compressed size (apples-to-apples baseline against ZIP-based formats)
   - `line_count`: number of lines in the `.hemo` file
2. **`hemo check <file>`** (Cold load + full parse + full recalc)
3. **`hemo read <file>`** (Cold load + summary JSON)
4. **`hemo read <file> --range A1:D50`** (Bounded range read)
5. **`hemo mutate <copy> --cmd "set A1 999"`** (on a temp copy of the workbook so the original is never mutated: measures load + incremental recalc + canonical save)

Output:
- Print a clean summary table to stdout (Workbook, Raw KB, Gzip KB, `check` ms / Peak RAM MB / CPU ms, `mutate` ms / Peak RAM MB, Status).
- Write structured JSON to `-OutJson` containing timestamp, label, build mode, hardware info (CPU name, logical cores, OS version), and per-workbook metrics.

### 4. Documentation (`benchmarks/README.md`)
Document how to build in release mode, generate workbooks, run the harness, and compare two result JSON files (e.g., `baseline.json` vs `p13d.json`).

### 5. Hygiene
- Strictly NO mouse/pointer code and NO `"Excel"` naming in scripts, variables, or file names.
- All scripts must work in Windows PowerShell 5.1 (no `&&`, no PS 7-only syntax).

## Evaluation & Verification Criteria
1. Run `powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1 -Release` -> exit 0; `hemo.exe` builds cleanly with `--release --opt 3 --lto thin`.
2. Run `powershell -ExecutionPolicy Bypass -File benchmarks/generate_workbooks.ps1` -> generates all 4 workbooks cleanly.
3. Run `powershell -ExecutionPolicy Bypass -File benchmarks/run_perf.ps1 -Label p13a_baseline -OutJson benchmarks/results/p13a_baseline.json -Iterations 3` -> completes cleanly (or records exact timeout if W3 exceeds 120s pre-optimization), writes valid JSON, and prints the baseline table.
4. Verify `w1_small_model.hemo` and `w4_deep_chain.hemo` exit 0 on `hemo.exe check`.
5. Run `blood.exe check`, `blood.exe lint`, `blood.exe test` -> 0 failures, 0 lint findings.
6. Record the captured `p13a_baseline` numbers in `HANDOFF_LOG.md` so `P13B`–`P13D` can compare directly against them.
