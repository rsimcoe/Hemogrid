param(
    [string]$ExePath = '.\hemo.exe',
    [int]$Iterations = 3,
    [string[]]$Workbooks = @(),
    [string]$OutJson = 'benchmarks\results\latest.json',
    [string]$Label = 'baseline',
    [int]$TimeoutSeconds = 120,
    [string]$BuildMode = ''
)

# Repeatable performance baseline harness for Hemogrid.
# Measures file size (raw + gzipped), check, read, bounded read and mutate
# (on a temp copy) for W1-W4. Windows PowerShell 5.1 compatible.

$ErrorActionPreference = 'Stop'

if ($Iterations -lt 1) { throw "Iterations must be at least 1 (got $Iterations)." }
if ($TimeoutSeconds -lt 1) { throw "TimeoutSeconds must be at least 1 (got $TimeoutSeconds)." }

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Split-Path -Parent $scriptDir
$workbooksDir = Join-Path $scriptDir 'workbooks'

function Resolve-FromRepo([string]$path) {
    if ([System.IO.Path]::IsPathRooted($path)) { return [System.IO.Path]::GetFullPath($path) }
    return [System.IO.Path]::GetFullPath((Join-Path $repoRoot $path))
}

$exeFull = Resolve-FromRepo $ExePath
if (-not (Test-Path -LiteralPath $exeFull -PathType Leaf)) {
    throw "Executable not found: $exeFull. Build it first with scripts\build-windows.ps1 [-Release]."
}
$outJsonFull = Resolve-FromRepo $OutJson
$outDir = Split-Path -Parent $outJsonFull
if (-not (Test-Path -LiteralPath $outDir -PathType Container)) {
    New-Item -ItemType Directory -Path $outDir -Force | Out-Null
}

# Load the compiled measurement helper (keeps System.Diagnostics.Process launch
# semantics while sampling CPU + peak working set from a retained handle).
$perfSource = @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

public sealed class HemoPerfResult {
    public bool TimedOut;
    public bool ExitCodeAvailable;
    public int ExitCode;
    public double WallMs;
    public double CpuMs;
    public double PeakRamBytes;
    public long StdoutBytes;
    public long StderrBytes;
    public string StderrPreview;
}

public static class HemoPerfRunner {
    [StructLayout(LayoutKind.Sequential)]
    private struct FILETIME { public uint Low; public uint High; }

    [StructLayout(LayoutKind.Sequential)]
    private struct PROCESS_MEMORY_COUNTERS {
        public uint cb;
        public uint PageFaultCount;
        public UIntPtr PeakWorkingSetSize;
        public UIntPtr WorkingSetSize;
        public UIntPtr QuotaPeakPagedPoolUsage;
        public UIntPtr QuotaPagedPoolUsage;
        public UIntPtr QuotaPeakNonPagedPoolUsage;
        public UIntPtr QuotaNonPagedPoolUsage;
        public UIntPtr PagefileUsage;
        public UIntPtr PeakPagefileUsage;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr OpenProcess(uint access, bool inheritHandle, int processId);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr handle);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetProcessTimes(IntPtr hProcess, out FILETIME creation, out FILETIME exit, out FILETIME kernel, out FILETIME user);

    [DllImport("psapi.dll", SetLastError = true)]
    private static extern bool GetProcessMemoryInfo(IntPtr hProcess, out PROCESS_MEMORY_COUNTERS counters, uint cb);

    private static double FileTimeToMs(FILETIME ft) {
        ulong v = ((ulong)ft.High << 32) | (ulong)ft.Low;
        return (double)v / 10000.0;
    }

    public static HemoPerfResult Run(string fileName, string arguments, string workingDir, int timeoutMs) {
        HemoPerfResult res = new HemoPerfResult();
        res.StderrPreview = "";
        ProcessStartInfo psi = new ProcessStartInfo();
        psi.FileName = fileName;
        psi.Arguments = arguments;
        psi.WorkingDirectory = workingDir;
        psi.UseShellExecute = false;
        psi.RedirectStandardOutput = true;
        psi.RedirectStandardError = true;
        psi.CreateNoWindow = true;

        string outText = "";
        string errText = "";
        using (Process p = new Process()) {
            p.StartInfo = psi;
            Stopwatch sw = Stopwatch.StartNew();
            p.Start();
            IntPtr handle = IntPtr.Zero;
            // Own a process handle so CPU/peak memory stay queryable after exit.
            try {
                handle = OpenProcess(0x0400 | 0x0010 | 0x1000, false, p.Id);
            } catch { }
            if (handle == IntPtr.Zero) {
                try { handle = p.Handle; } catch { }
            }

            System.Threading.Tasks.Task<string> outTask = p.StandardOutput.ReadToEndAsync();
            System.Threading.Tasks.Task<string> errTask = p.StandardError.ReadToEndAsync();

            double peak = 0;
            double cpuPolled = 0;
            bool timedOut = false;
            while (true) {
                bool exited = false;
                try { exited = p.HasExited; } catch { exited = true; }
                if (exited) break;
                try {
                    p.Refresh();
                    long ws = p.PeakWorkingSet64;
                    if (ws > peak) peak = (double)ws;
                    double cpu = p.TotalProcessorTime.TotalMilliseconds;
                    if (cpu > cpuPolled) cpuPolled = cpu;
                } catch { }
                if (sw.ElapsedMilliseconds >= timeoutMs) {
                    timedOut = true;
                    try { p.Kill(); } catch { }
                    break;
                }
                Thread.Sleep(1);
            }

            if (timedOut) {
                try { p.WaitForExit(5000); } catch { }
            } else {
                try { p.WaitForExit(); } catch { }
            }
            sw.Stop();

            res.TimedOut = timedOut;
            res.WallMs = sw.Elapsed.TotalMilliseconds;
            if (!timedOut) {
                try {
                    res.ExitCode = p.ExitCode;
                    res.ExitCodeAvailable = true;
                } catch { }
            }

            if (handle != IntPtr.Zero) {
                FILETIME c, e, k, u;
                if (GetProcessTimes(handle, out c, out e, out k, out u)) {
                    double total = FileTimeToMs(k) + FileTimeToMs(u);
                    if (total > cpuPolled) cpuPolled = total;
                }
                PROCESS_MEMORY_COUNTERS pmc = new PROCESS_MEMORY_COUNTERS();
                pmc.cb = (uint)Marshal.SizeOf(typeof(PROCESS_MEMORY_COUNTERS));
                if (GetProcessMemoryInfo(handle, out pmc, pmc.cb)) {
                    double peakMem = (double)pmc.PeakWorkingSetSize.ToUInt64();
                    if (peakMem > peak) peak = peakMem;
                }
                try { CloseHandle(handle); } catch { }
            }

            res.CpuMs = cpuPolled;
            res.PeakRamBytes = peak;

            try { if (outTask.Wait(5000)) outText = outTask.Result ?? ""; } catch { }
            try { if (errTask.Wait(5000)) errText = errTask.Result ?? ""; } catch { }
            res.StdoutBytes = Encoding.UTF8.GetByteCount(outText);
            res.StderrBytes = Encoding.UTF8.GetByteCount(errText);
            if (errText.Length > 500) res.StderrPreview = errText.Substring(0, 500);
            else res.StderrPreview = errText;
        }
        return res;
    }
}
'@
Add-Type -TypeDefinition $perfSource -Language CSharp

function ConvertTo-QuotedArg([string]$arg) {
    if ($null -eq $arg) { $arg = '' }
    if ($arg.Length -eq 0) { return '""' }
    if ($arg -notmatch '[\s"]') { return $arg }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    $backslashes = 0
    foreach ($ch in $arg.ToCharArray()) {
        if ($ch -eq [char]92) {
            $backslashes++
        }
        elseif ($ch -eq [char]34) {
            [void]$sb.Append(('\' * ($backslashes * 2 + 1)))
            [void]$sb.Append('"')
            $backslashes = 0
        }
        else {
            if ($backslashes -gt 0) {
                [void]$sb.Append(('\' * $backslashes))
                $backslashes = 0
            }
            [void]$sb.Append($ch)
        }
    }
    if ($backslashes -gt 0) {
        [void]$sb.Append(('\' * ($backslashes * 2)))
    }
    [void]$sb.Append('"')
    return $sb.ToString()
}

function Join-CommandArgs([string[]]$Arguments) {
    $parts = @()
    foreach ($a in $Arguments) { $parts += (ConvertTo-QuotedArg $a) }
    return ($parts -join ' ')
}

function Get-Median([double[]]$values) {
    if ($null -eq $values -or $values.Count -eq 0) { return 0.0 }
    $sorted = @($values | Sort-Object)
    $n = $sorted.Count
    $mid = [int][Math]::Floor($n / 2)
    if (($n % 2) -eq 1) { return [double]$sorted[$mid] }
    return ([double]$sorted[$mid - 1] + [double]$sorted[$mid]) / 2.0
}

function Invoke-Measured {
    param(
        [string]$FileName,
        [string]$ArgLine,
        [string]$WorkingDir,
        [int]$TimeoutMs
    )
    $r = [HemoPerfRunner]::Run($FileName, $ArgLine, $WorkingDir, $TimeoutMs)
    $exitCode = $null
    if ($r.ExitCodeAvailable) { $exitCode = [int]$r.ExitCode }
    return [ordered]@{
        wall_ms = [Math]::Round([double]$r.WallMs, 2)
        cpu_ms = [Math]::Round([double]$r.CpuMs, 2)
        peak_ram_mb = [Math]::Round([double]$r.PeakRamBytes / 1MB, 2)
        timed_out = [bool]$r.TimedOut
        exit_code = $exitCode
        stdout_bytes = [long]$r.StdoutBytes
        stderr_bytes = [long]$r.StderrBytes
        stderr_preview = [string]$r.StderrPreview
    }
}

function Invoke-Operation {
    param(
        [string]$FileName,
        [string]$WorkingDir,
        [string[]]$Arguments,
        [int]$Iterations,
        [int]$TimeoutSeconds,
        [scriptblock]$Prepare = $null
    )
    $argLine = Join-CommandArgs $Arguments
    $timeoutMs = $TimeoutSeconds * 1000

    if ($null -ne $Prepare) { & $Prepare }
    $warmup = Invoke-Measured -FileName $FileName -ArgLine $argLine -WorkingDir $WorkingDir -TimeoutMs $timeoutMs

    $runs = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt $Iterations; $i++) {
        if ($null -ne $Prepare) { & $Prepare }
        $m = Invoke-Measured -FileName $FileName -ArgLine $argLine -WorkingDir $WorkingDir -TimeoutMs $timeoutMs
        [void]$runs.Add($m)
    }

    $walls = @()
    $cpus = @()
    $rams = @()
    $exitCodes = @()
    $anyTimeout = $false
    $allOk = $true
    foreach ($run in $runs) {
        $walls += [double]$run['wall_ms']
        $cpus += [double]$run['cpu_ms']
        $rams += [double]$run['peak_ram_mb']
        $exitCodes += $run['exit_code']
        if ($run['timed_out']) { $anyTimeout = $true; $allOk = $false }
        if ($null -eq $run['exit_code'] -or [int]$run['exit_code'] -ne 0) { $allOk = $false }
    }
    $maxRam = 0.0
    foreach ($v in $rams) { if ($v -gt $maxRam) { $maxRam = $v } }

    $result = [ordered]@{
        command = $argLine
        iterations = $Iterations
        warmup_runs = 1
        timeout_seconds = $TimeoutSeconds
        all_ok = $allOk
        any_timed_out = $anyTimeout
        exit_codes = @($exitCodes)
        wall_ms_median = [Math]::Round((Get-Median ([double[]]$walls)), 2)
        wall_ms_min = [Math]::Round((($walls | Measure-Object -Minimum).Minimum), 2)
        wall_ms_max = [Math]::Round((($walls | Measure-Object -Maximum).Maximum), 2)
        cpu_ms_median = [Math]::Round((Get-Median ([double[]]$cpus)), 2)
        cpu_ms_min = [Math]::Round((($cpus | Measure-Object -Minimum).Minimum), 2)
        peak_ram_mb_median = [Math]::Round((Get-Median ([double[]]$rams)), 2)
        peak_ram_mb_max = [Math]::Round($maxRam, 2)
        warmup = $warmup
        runs = @($runs.ToArray())
    }
    return $result
}

function Get-FileMetrics([string]$Path) {
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $lineCount = [System.IO.File]::ReadAllLines($Path).Length
    $ms = New-Object System.IO.MemoryStream
    try {
        $gzs = New-Object System.IO.Compression.GZipStream($ms, [System.IO.Compression.CompressionMode]::Compress, $true)
        try {
            $gzs.Write($bytes, 0, $bytes.Length)
        }
        finally {
            $gzs.Dispose()
        }
        $gzipBytes = $ms.Length
    }
    finally {
        $ms.Dispose()
    }
    return [ordered]@{
        file_bytes = [long]$bytes.Length
        gzip_bytes = [long]$gzipBytes
        line_count = [long]$lineCount
    }
}

# Resolve build mode: explicit parameter, build marker written by build-windows.ps1, or unknown.
$resolvedBuildMode = $BuildMode
if ([string]::IsNullOrEmpty($resolvedBuildMode)) {
    $markerPath = $exeFull + '.buildmode'
    if (Test-Path -LiteralPath $markerPath -PathType Leaf) {
        $resolvedBuildMode = (Get-Content -LiteralPath $markerPath -Raw).Trim()
    }
    else {
        $resolvedBuildMode = 'unknown'
    }
}

# Hardware information.
$cpuName = 'unknown'
try {
    $cpuName = [string](Get-ItemProperty -LiteralPath 'HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor\0' -Name ProcessorNameString -ErrorAction Stop).ProcessorNameString
    $cpuName = $cpuName.Trim()
} catch { }
$osCaption = 'unknown'
$osVersion = [Environment]::OSVersion.VersionString
$totalRamMb = 0
try {
    $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
    $osCaption = [string]$os.Caption
    $osVersion = [string]$os.Version
    $totalRamMb = [int][Math]::Round([double]$os.TotalVisibleMemorySize / 1024.0)
} catch { }

$hardware = [ordered]@{
    cpu_name = $cpuName
    logical_cores = [int][Environment]::ProcessorCount
    os_caption = $osCaption
    os_version = $osVersion
    os_architecture = [string]$env:PROCESSOR_ARCHITECTURE
    total_ram_mb = $totalRamMb
}

$catalog = @(
    @{ key = 'w1'; name = 'w1_small_model'; file = 'w1_small_model.grid'; description = 'Small 12-month multi-sheet model (~1,000 cells, ~350 formulas, 3 sheets)' },
    @{ key = 'w2'; name = 'w2_medium_model'; file = 'w2_medium_model.grid'; description = 'Medium 4-sheet model (~10,000 cells, ~2,500 formulas, 500+ range formulas)' },
    @{ key = 'w3'; name = 'w3_large_dataset'; file = 'w3_large_dataset.grid'; description = 'Large 25k-row dataset (~100,000 cells + 250 rollup formulas, 2 sheets)' },
    @{ key = 'w4'; name = 'w4_deep_chain'; file = 'w4_deep_chain.grid'; description = 'Deep 5,000-formula dependency chain + 200 range subscriptions' }
)

# Optional workbook filter (accepts keys w1..w4, names, file names, or comma-separated lists).
$filterTokens = @()
foreach ($w in $Workbooks) {
    if ($null -eq $w) { continue }
    foreach ($piece in ([string]$w -split ',')) {
        $t = $piece.Trim().ToLowerInvariant()
        if ($t.Length -gt 0) { $filterTokens += $t }
    }
}
$selected = @()
foreach ($entry in $catalog) {
    if ($filterTokens.Count -eq 0) {
        $selected += $entry
        continue
    }
    $hit = $false
    foreach ($t in $filterTokens) {
        $baseName = [System.IO.Path]::GetFileNameWithoutExtension($entry.file).ToLowerInvariant()
        if ($t -eq $entry.key -or $t -eq $entry.name -or $t -eq $entry.file.ToLowerInvariant() -or $t -eq $baseName) {
            $hit = $true
            break
        }
    }
    if ($hit) { $selected += $entry }
}
if ($selected.Count -eq 0) {
    throw ("No workbooks matched filter: " + ($filterTokens -join ', ') + ". Valid keys: w1, w2, w3, w4.")
}

foreach ($entry in $selected) {
    $p = Join-Path $workbooksDir $entry.file
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) {
        throw "Workbook not found: $p. Run benchmarks\generate_workbooks.ps1 first."
    }
}

Write-Host "Hemogrid performance harness"
Write-Host ("  label        : " + $Label)
Write-Host ("  executable   : " + $exeFull)
Write-Host ("  build mode   : " + $resolvedBuildMode)
Write-Host ("  iterations   : " + $Iterations + " timed (+1 warmup per operation)")
Write-Host ("  timeout      : " + $TimeoutSeconds + " s per invocation")
Write-Host ("  workbooks    : " + (($selected | ForEach-Object { $_.name }) -join ', '))

$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('hemogrid_perf_' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null

$workbookResults = @()
try {
    foreach ($entry in $selected) {
        $wbPath = Join-Path $workbooksDir $entry.file
        Write-Host ("Measuring " + $entry.name + " ...")
        $fileMetrics = Get-FileMetrics $wbPath
        $mutateCopy = Join-Path $tempRoot ($entry.name + '.mutate.grid')
        $prepareCopy = {
            Copy-Item -LiteralPath $wbPath -Destination $mutateCopy -Force
        }.GetNewClosure()

        $ops = [ordered]@{}
        $ops['check'] = Invoke-Operation -FileName $exeFull -WorkingDir $repoRoot -Arguments @('check', $wbPath) -Iterations $Iterations -TimeoutSeconds $TimeoutSeconds
        $ops['read'] = Invoke-Operation -FileName $exeFull -WorkingDir $repoRoot -Arguments @('read', $wbPath) -Iterations $Iterations -TimeoutSeconds $TimeoutSeconds
        $ops['read_range'] = Invoke-Operation -FileName $exeFull -WorkingDir $repoRoot -Arguments @('read', $wbPath, '--range', 'A1:D50') -Iterations $Iterations -TimeoutSeconds $TimeoutSeconds
        $ops['mutate'] = Invoke-Operation -FileName $exeFull -WorkingDir $repoRoot -Arguments @('mutate', $mutateCopy, '--cmd', 'set A1 999') -Iterations $Iterations -TimeoutSeconds $TimeoutSeconds -Prepare $prepareCopy

        $issues = @()
        foreach ($opName in @('check', 'read', 'read_range', 'mutate')) {
            $op = $ops[$opName]
            if ($op['any_timed_out']) { $issues += ('timeout:' + $opName) }
            else {
                foreach ($code in $op['exit_codes']) {
                    if ($null -eq $code) { $issues += ('noexit:' + $opName); break }
                    if ([int]$code -ne 0) { $issues += ('exit' + [int]$code + ':' + $opName); break }
                }
            }
        }
        $status = 'ok'
        if ($issues.Count -gt 0) { $status = ($issues -join '; ') }

        $wbResult = [ordered]@{
            name = $entry.name
            key = $entry.key
            description = $entry.description
            path = $wbPath
            status = $status
            file_bytes = $fileMetrics['file_bytes']
            gzip_bytes = $fileMetrics['gzip_bytes']
            line_count = $fileMetrics['line_count']
            file_kb = [Math]::Round($fileMetrics['file_bytes'] / 1024.0, 2)
            gzip_kb = [Math]::Round($fileMetrics['gzip_bytes'] / 1024.0, 2)
            ops = $ops
        }
        $workbookResults += $wbResult
    }
}
finally {
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

$timestamp = [DateTime]::UtcNow.ToString('o')
$report = [ordered]@{
    schema_version = 1
    timestamp = $timestamp
    label = $Label
    build_mode = $resolvedBuildMode
    hardware = $hardware
    config = [ordered]@{
        exe_path = $exeFull
        iterations = $Iterations
        warmup_runs = 1
        timeout_seconds = $TimeoutSeconds
        workbooks_dir = $workbooksDir
        workbooks_filter = @($filterTokens)
    }
    workbooks = @($workbookResults)
}

$json = ($report | ConvertTo-Json -Depth 16).Replace("`r`n", "`n")
$tmpJson = $outJsonFull + '.tmp'
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($tmpJson, $json + "`n", $utf8NoBom)
Move-Item -LiteralPath $tmpJson -Destination $outJsonFull -Force

# Summary table (fixed-width lines so trailing Status never wraps/clips).
$fmt = '{0,-16} {1,9} {2,8} {3,9} {4,11} {5,11} {6,10} {7,11}  {8}'
Write-Host ""
Write-Host ("Summary (label=" + $Label + ", build=" + $resolvedBuildMode + ", median of " + $Iterations + " timed runs):")
Write-Host ($fmt -f 'Workbook', 'Raw KB', 'Gzip KB', 'check ms', 'check RAM MB', 'check CPU ms', 'mutate ms', 'mutate RAM MB', 'Status')
Write-Host ($fmt -f ('-' * 16), ('-' * 9), ('-' * 8), ('-' * 9), ('-' * 11), ('-' * 11), ('-' * 10), ('-' * 11), ('-' * 10))
foreach ($wb in $workbookResults) {
    $checkOp = $wb['ops']['check']
    $mutateOp = $wb['ops']['mutate']
    $line = $fmt -f $wb['name'], $wb['file_kb'], $wb['gzip_kb'], $checkOp['wall_ms_median'], $checkOp['peak_ram_mb_median'], $checkOp['cpu_ms_median'], $mutateOp['wall_ms_median'], $mutateOp['peak_ram_mb_median'], $wb['status']
    Write-Host $line
}
Write-Host ""
Write-Host ("JSON written to " + $outJsonFull)

$anyFailure = $false
foreach ($wb in $workbookResults) {
    if ($wb['status'] -ne 'ok') { $anyFailure = $true }
}
if ($anyFailure) { exit 1 }
exit 0
