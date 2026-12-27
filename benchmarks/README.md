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

## 5. Head-to-head comparison with control baselines (P17B)

This suite compares the release Hemogrid CLI against the dominant `.xlsx`
toolchains on the same deterministic W1-W4 workloads, and records file-size,
LLM token footprint, diff cleanliness and Pillar 2 reliability results.

### 5.1 Generate the matching `.xlsx` workbooks and metadata

```powershell
python benchmarks\generate_xlsx_workbooks.py
```

Prerequisites: Python 3 with `openpyxl` installed, `hemo.exe` built in release
mode, and the W1-W4 `.hemo` files already generated by
`benchmarks\generate_workbooks.ps1`. The script:

- verifies the deterministic Python workbook models cell-for-cell against the
  generated `.hemo` files (sheets, cells, formulas, number formats, widths),
  then writes exact `.xlsx` equivalents to `benchmarks/workbooks/`:
  `w1_small_model.xlsx`, `w2_medium_model.xlsx`, `w3_large_dataset.xlsx`,
  `w4_deep_chain.xlsx` (W3 uses `openpyxl` write-only mode for the 100k cells;
  its zip timestamps and document properties are normalized for determinism).
- writes `benchmarks/results/p17b_xlsx_metadata.json` containing per workbook:
  - `xlsx_bytes` (compressed on disk) and `xlsx_unzipped_xml_bytes` (sum of all
    `.xml` entries in the zip, i.e. what a parser actually reads)
  - `hemo_raw_bytes` and `hemo_gzip_bytes` measured on a temp copy after
    canonical `hemo format` coalescing (originals are never modified)
  - LLM token footprint estimates (`round(chars / 4)`) with exact char/byte
    counts for canonical `.hemo`, uncompressed `.xlsx` XML, and
    `hemo read --compact` on a 50-row slice of the first sheet
  - 1-cell git diff metrics: changing one formula cell in canonical `.hemo`
    produces a 1-line text diff, whereas changing the same cell in `.xlsx` via
    `openpyxl` load/save is binary to git and reports changed zip entries plus
    decompressed XML diff lines.

Note: `openpyxl` cannot calculate formulas. The generated `.xlsx` files store
formula strings without cached values; this limitation is reported explicitly
(`recalculates_formulas: false`) in both metadata and the comparison report.

### 5.2 Run the head-to-head benchmark

```powershell
powershell -ExecutionPolicy Bypass -File benchmarks\compare_spreadsheets.ps1 -Iterations 3
```

Parameters:

| Parameter | Default | Meaning |
|---|---|---|
| `-Iterations` | `3` | Timed runs per operation (each op also does 1 warmup); medians reported. |
| `-Workbooks` | all `w1..w4` | Optional filter: keys, names, or comma-separated lists. |
| `-SkipCom` | off | Skip the desktop COM baseline entirely (recorded as `skipped_by_flag`). |
| `-ComProgId` | neutral registry derivation | COM ProgID for the `.xlsx` handler. When omitted, derived from `HKLM\SOFTWARE\Classes\.xlsx` (e.g. `Vendor.Sheet.12` -> `Vendor.Application`). Auto-skips cleanly with `skipped_not_registered` when unavailable. |
| `-OutJson` | `benchmarks\results\p17b_head_to_head.json` | Structured JSON report path. |
| `-OutMd` | `benchmarks\results\p17b_head_to_head.md` | Publication-ready Markdown report path. |
| `-ExePath` | `.\hemo.exe` | Hemogrid release executable to measure. |
| `-MetadataJson` | `benchmarks\results\p17b_xlsx_metadata.json` | Metadata emitted by `generate_xlsx_workbooks.py`. |
| `-TimeoutSeconds` | `120` | Per-operation timeout guard (kills and records an honest `timed_out` status instead of hanging). |

What is measured per workbook W1-W4:

1. **Hemogrid (`hemo.exe`):** cold load + full recalc (`hemo check`), and cold
   load + single-cell edit + recalc + atomic save (`hemo mutate <temp copy>
   --cmd "set A1 999"`).
2. **Python `openpyxl`:** measured in an isolated Python child process so wall
   time, CPU time and peak working set are collected the same way as
   `hemo.exe`: load + read, and load + set `A1=999` + save. Reported with
   `recalculates_formulas: false`.
3. **Desktop COM baseline:** when the `.xlsx` COM handler is registered and
   `-SkipCom` is not set, each measurement launches an isolated COM instance
   (`Visible=$false`, `DisplayAlerts=$false`): cold open + `CalculateFull`, and
   single-cell edit + `CalculateFull` + save on a fresh copy. Wall time covers
   COM activation through workbook close; CPU combines driver + COM host CPU;
   peak RAM is the max of driver and COM host peak working sets. Every run
   releases its COM objects, quits the instance, snapshots pre-existing host
   PIDs, and kills/records any surviving process started by the benchmark.
4. **LibreOffice Calc:** auto-detected on `PATH` and standard install paths;
   recorded as `skipped_not_installed` when absent.

The script also runs the **Pillar 2 reliability matrix** on temp copies of W1
and W4:

1. Revision conflict protection (external edit during `hemo mutate` -> exit 3
   `E_REVISION_CONFLICT`, file intact).
2. Malformed formula rejection (`hemo mutate --cmd "set A1 =SUM("` -> exit 1
   `E_FORMULA_SYNTAX`, prior valid file intact).
3. Deep cycle safety (5,000-formula W4 chain closed into a cycle -> exit 1
   `E_CIRCULAR_REF`, no crash, clean recovery when broken with `set A1 1`).
4. Zero stale cache (external edit to input `B2` -> immediate `hemo read` of
   dependent `B123` reflects the updated value, 0 stale reads).

### 5.3 Reading the report

`p17b_head_to_head.md` contains four tables:

- **Table 1: Cold Load + Full Recalc** - wall/CPU/peak-RAM medians for Hemogrid
  `check` vs `openpyxl` load (no recalc) vs desktop COM open + full calculate.
- **Table 2: Single-Cell Edit + Recalc + Save** - same baselines for the edit
  + recalc + save workflow.
- **Table 3: File Size, XML Bloat & LLM Token Footprint** - `.hemo` raw/gzip vs
  `.xlsx` zip/unzipped XML, XML/hemo ratio, estimated tokens for `.hemo`,
  unzipped `.xlsx` XML and a 50-row `hemo read --compact` slice, plus 1-cell
  diff metrics.
- **Table 4: Pillar 2 Reliability Matrix** - pass/fail and observed evidence
  for all four reliability checks.

Interpretation caveats:

- `openpyxl` does not recalculate formulas, so its timings exclude calculation
  work that Hemogrid and the COM baseline perform.
- COM timings include process activation overhead and desktop engine startup;
  the desktop COM host is a much larger process than the CLI.
- Token estimates are deterministic `chars / 4` approximations, reported with
  exact byte counts.
- All generated `.xlsx` workbooks under `benchmarks/workbooks/` and `*.tmp`
  artifacts are gitignored; `benchmarks/results/p17b_head_to_head.{json,md}`
  and `p17b_xlsx_metadata.json` are the committed result artifacts.
- The script exits `0` when all core Hemogrid/openpyxl operations succeed, all
  Pillar 2 checks pass, and zero tracked processes remain; skipped baselines
  (for example absent LibreOffice or COM) are recorded honestly in the report.
