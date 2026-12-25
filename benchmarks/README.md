# Hemogrid Performance Benchmarks

Repeatable local performance harness for Hemogrid (Phases P13+). It captures a
pre-optimization baseline (wall time, CPU time, peak RAM, and raw/gzipped `.hemo`
file size) for four deterministic synthetic workbooks (W1-W4) so later engine
work can be compared against exact captured numbers.

All scripts are Windows PowerShell 5.1 compatible and drive Hemogrid only
through headless CLI invocations.

## 1. Build `hemo.exe` in optimized release mode

```powershell
powershell -ExecutionPolicy Bypass -File scripts\build-windows.ps1 -Release
```

- With `-Release`, `hemo.exe` is built with:
  ```powershell
  blood.exe build cli.main -o hemo.exe --release --opt 3 --lto thin
  ```
- Without `-Release`, the same script preserves the fast default developer build:
  `blood.exe build cli.main -o hemo.exe`.
- The script prints whether `hemo.exe` was built in `dev` or
  `release (opt=3, lto=thin)` mode and writes that mode to `hemo.exe.buildmode`
  (gitignored) so `run_perf.ps1` can record it in the JSON report.
- `-SkipHemoBuild` still skips the Blood build and leaves the existing binary and
  its mode marker untouched.

## 2. Generate the deterministic benchmark workbooks

```powershell
powershell -ExecutionPolicy Bypass -File benchmarks\generate_workbooks.ps1
```

Outputs valid `hemo 1` workbooks (UTF-8 without BOM, LF line endings) under
`benchmarks/workbooks/` (gitignored; regenerate at any time):

| Workbook | File | Approx. contents |
|---|---|---|
| W1 | `w1_small_model.hemo` | ~1,003 populated cells, 356 formulas, 3 sheets (`Assumptions`, `Revenue`, `Summary`): 12-month model with cross-sheet references, `SUM`, `AVERAGE`, `IF`, `ROUND`, `SUMIF`, `COUNTIF`, `VLOOKUP`, currency/percent formats, column widths. |
| W2 | `w2_medium_model.hemo` | ~10,132 populated cells, 2,518 formulas, 4 sheets (`Assumptions`, `Drivers`, `PnL`, `Rollup`): direct cell formulas, 504 range formulas (`SUM`, `AVERAGE`, `SUMIF`, `COUNTIF`, `COUNT`), 46 `VLOOKUP` formulas, cross-sheet references, per-cell currency/percent formatting. |
| W3 | `w3_large_dataset.hemo` | 25,000 rows x 4 columns = 100,004 `Data` cells (25,000 `=B<r>*C<r>` formulas) + 250 rollup formulas on `Summary` over `Data!A2:D25001`, 2 sheets. |
| W4 | `w4_deep_chain.hemo` | 5,000-formula chain `A1..A5001` (`=A<r-1>+1`) + 200 range subscriptions `B1..B200` (`=SUM(A1:A5001)`) on `Sheet1`. |

Use `-Scale` to shrink W3 for quick smoke runs (default `1`):

```powershell
powershell -ExecutionPolicy Bypass -File benchmarks\generate_workbooks.ps1 -Scale 0.25
```

The generator uses `System.IO.StreamWriter` with a 64 KiB buffer so the 100k-row
workbook is written in well under two seconds.

## 3. Run the harness

From the repository root:

```powershell
powershell -ExecutionPolicy Bypass -File benchmarks\run_perf.ps1 -Label p13a_baseline -OutJson benchmarks\results\p13a_baseline.json -Iterations 3
```

### Parameters

| Parameter | Default | Meaning |
|---|---|---|
| `-ExePath` | `.\hemo.exe` | Executable to measure (relative paths resolve against the repository root). |
| `-Iterations` | `3` | Number of timed runs per operation (minimum `1`). Each operation also performs 1 warmup run whose result is kept in JSON but excluded from medians. |
| `-Workbooks` | all four (`w1`..`w4`) | Optional filter: keys (`w1`, `w2`, ...), names, file names, or comma-separated lists (e.g. `-Workbooks w1,w4`). |
| `-OutJson` | `benchmarks\results\latest.json` | Destination JSON report. Written atomically via `<name>.tmp` (gitignored). |
| `-Label` | `baseline` | Free-form label stored in the JSON report. |
| `-TimeoutSeconds` | `120` | Per-invocation timeout. Slow workloads are killed and recorded with `"timed_out": true` instead of hanging. |
| `-BuildMode` | auto | Optional override; otherwise read from `hemo.exe.buildmode` (or `unknown`). |

### Measurements

For each selected workbook the runner records:

1. **File metrics:** `file_bytes`, `gzip_bytes` (in-memory `GZipStream`), `line_count`.
2. **`check <file>`** — cold load + parse + full recalc.
3. **`read <file>`** — cold load + summary JSON.
4. **`read <file> --range A1:D50`** — bounded range read.
5. **`mutate <temp copy> --cmd "set A1 999"`** — load + incremental recalc + canonical save, always on a fresh temporary copy so the generated workbook is never modified.

Each invocation is launched with `System.Diagnostics.Process` and records wall
time (`Stopwatch`), process CPU time, peak working set (`PeakWorkingSet64` in
MB), exit code, stdout/stderr byte counts, and a short stderr preview. Reports
include median and min values, plus every timed run under `ops.<name>.runs`.
JSON also includes timestamp, label, build mode, and hardware info (CPU name,
logical cores, OS, total RAM).

Note on CPU time: Windows accounts process CPU time at scheduler-tick
granularity (~15.6 ms in practice), so very short operations (especially W1)
can report values of `0` or small multiples of ~15.6 ms even when wall time is
stable; wall time is the sharper metric at that scale. Peak RAM is sampled from
`PeakWorkingSet64` plus the process handle's recorded peak.

The stdout summary table shows Workbook, Raw KB, Gzip KB, `check` ms / Peak RAM
MB / CPU ms, `mutate` ms / Peak RAM MB, and Status (`ok`, or issues such as
`timeout:check` / `exit1:mutate`). The script exits `0` only when every selected
workbook has status `ok`; timeouts are still written to JSON cleanly.

Generated workbooks (`benchmarks/workbooks/`) and `*.tmp` result files are
gitignored; committed summary JSON reports such as
`benchmarks/results/p13a_baseline.json` belong in the repository.

## 4. Compare two result files

For example, compare the pre-optimization baseline with a later run:

```powershell
$basePath = 'benchmarks\results\p13a_baseline.json'
$candPath = 'benchmarks\results\p13d.json'
$base = Get-Content -LiteralPath $basePath -Raw | ConvertFrom-Json
$cand = Get-Content -LiteralPath $candPath -Raw | ConvertFrom-Json

foreach ($b in $base.workbooks) {
    $c = $cand.workbooks | Where-Object { $_.name -eq $b.name }
    if ($null -eq $c) { continue }
    foreach ($op in @('check', 'read', 'read_range', 'mutate')) {
        $bo = $b.ops.$op
        $co = $c.ops.$op
        $speedup = if ($co.wall_ms_median -gt 0) { [math]::Round($bo.wall_ms_median / $co.wall_ms_median, 2) } else { 0 }
        [pscustomobject]@{
            Workbook  = $b.name
            Op        = $op
            BaseMs    = $bo.wall_ms_median
            CandMs    = $co.wall_ms_median
            SpeedupX  = $speedup
            BaseRamMB = $bo.peak_ram_mb_median
            CandRamMB = $co.peak_ram_mb_median
        }
    }
}
```

Also compare `file_kb` / `gzip_kb` on each workbook entry for file-size changes
(e.g. range-coalesced format serialization).
