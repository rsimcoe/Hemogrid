param(
    [int]$Iterations = 3,
    [string[]]$Workbooks = @(),
    [switch]$SkipCom,
    [string]$ComProgId = '',
    [string]$OutJson = 'benchmarks\results\p17b_head_to_head.json',
    [string]$OutMd = 'benchmarks\results\p17b_head_to_head.md',
    [string]$ExePath = '.\hemo.exe',
    [string]$MetadataJson = 'benchmarks\results\p17b_xlsx_metadata.json',
    [int]$TimeoutSeconds = 120
)

# Head-to-head system performance, file-size/token footprint and reliability
# benchmark for Hemogrid (release hemo.exe) vs Python openpyxl, a local desktop
# COM spreadsheet baseline and LibreOffice Calc (auto-detected).
# Windows PowerShell 5.1 compatible.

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
    throw "Executable not found: $exeFull. Build it first with scripts\build-windows.ps1 -Release."
}
$outJsonFull = Resolve-FromRepo $OutJson
$outMdFull = Resolve-FromRepo $OutMd
$metadataFull = Resolve-FromRepo $MetadataJson
foreach ($p in @($outJsonFull, $outMdFull)) {
    $dir = Split-Path -Parent $p
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
}

# ---------------------------------------------------------------------------
# Process measurement helper (wall, CPU, peak working set, captured output)
# ---------------------------------------------------------------------------

$perfSource = @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

public sealed class ComparePerfResult {
    public bool TimedOut;
    public bool ExitCodeAvailable;
    public int ExitCode;
    public double WallMs;
    public double CpuMs;
    public double PeakRamBytes;
    public string StdoutText;
    public string StderrText;
}

public static class ComparePerfRunner {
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

    public static ComparePerfResult Run(string fileName, string arguments, string workingDir, int timeoutMs) {
        ComparePerfResult res = new ComparePerfResult();
        res.StdoutText = "";
        res.StderrText = "";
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
            res.StdoutText = outText;
            res.StderrText = errText;
        }
        return res;
    }
}
'@
Add-Type -TypeDefinition $perfSource -Language CSharp

# ---------------------------------------------------------------------------
# Generic helpers
# ---------------------------------------------------------------------------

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
    if ($null -eq $values -or $values.Count -eq 0) { return $null }
    $sorted = @($values | Sort-Object)
    $n = $sorted.Count
    $mid = [int][Math]::Floor($n / 2)
    if (($n % 2) -eq 1) { return [double]$sorted[$mid] }
    return ([double]$sorted[$mid - 1] + [double]$sorted[$mid]) / 2.0
}

function Round2([object]$v) {
    if ($null -eq $v) { return $null }
    return [Math]::Round([double]$v, 2)
}

function Parse-LastJsonObject([string]$text) {
    if ([string]::IsNullOrEmpty($text)) { return $null }
    $trim = $text.Trim()
    if ($trim.Length -eq 0) { return $null }
    $lines = $trim -split "`r?`n"
    for ($i = $lines.Count - 1; $i -ge 0; $i--) {
        $ln = $lines[$i].Trim()
        if ($ln.StartsWith('{')) {
            try { return ($ln | ConvertFrom-Json) } catch { }
        }
    }
    try { return ($trim | ConvertFrom-Json) } catch { }
    return $null
}

function Get-DiagnosticCodes([string]$stderrText) {
    $codes = @()
    $env = Parse-LastJsonObject $stderrText
    if ($null -ne $env -and $null -ne $env.diagnostics) {
        foreach ($d in @($env.diagnostics)) {
            if ($null -ne $d.code) { $codes += [string]$d.code }
        }
    }
    return $codes
}

function Get-FileSha256([string]$path) {
    return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
}

function Format-Inv([object]$v, [string]$fmt) {
    if ($null -eq $v) { return 'n/a' }
    return ([double]$v).ToString($fmt, [System.Globalization.CultureInfo]::InvariantCulture)
}

function Md-Escape([string]$s) {
    if ($null -eq $s) { return '' }
    return ($s -replace '\|', '\|' -replace "`r?`n", ' ')
}

function Invoke-Measured {
    param(
        [string]$FileName,
        [string]$ArgLine,
        [string]$WorkingDir,
        [int]$TimeoutMs
    )
    $r = [ComparePerfRunner]::Run($FileName, $ArgLine, $WorkingDir, $TimeoutMs)
    $exitCode = $null
    if ($r.ExitCodeAvailable) { $exitCode = [int]$r.ExitCode }
    $status = 'ok'
    if ($r.TimedOut) { $status = 'timed_out' }
    elseif ($null -eq $exitCode) { $status = 'no_exit' }
    elseif ($exitCode -ne 0) { $status = ('exit' + $exitCode) }
    return [ordered]@{
        status = $status
        wall_ms = [Math]::Round([double]$r.WallMs, 2)
        cpu_ms = [Math]::Round([double]$r.CpuMs, 2)
        peak_ram_mb = [Math]::Round([double]$r.PeakRamBytes / 1MB, 2)
        timed_out = [bool]$r.TimedOut
        exit_code = $exitCode
        stdout = [string]$r.StdoutText
        stderr = [string]$r.StderrText
    }
}

function Summarize-Op {
    param(
        [object[]]$Runs,
        [object]$Warmup,
        [int]$Iterations,
        [int]$TimeoutSeconds,
        [string]$StatusOverride = ''
    )
    $runList = @()
    if ($null -ne $Runs) { $runList = @($Runs) }
    $okRuns = @($runList | Where-Object { $_['status'] -eq 'ok' })
    $walls = @(); $cpus = @(); $rams = @(); $exitCodes = @()
    $anyTimeout = $false
    $allOk = $true
    foreach ($run in $runList) {
        $exitCodes += $run['exit_code']
        if ($run['timed_out']) { $anyTimeout = $true; $allOk = $false }
        if ($run['status'] -ne 'ok') { $allOk = $false }
    }
    if ($runList.Count -eq 0) { $allOk = $false }
    foreach ($run in $okRuns) {
        $walls += [double]$run['wall_ms']
        $cpus += [double]$run['cpu_ms']
        $rams += [double]$run['peak_ram_mb']
    }
    $status = $StatusOverride
    if ([string]::IsNullOrEmpty($status)) {
        if ($anyTimeout) { $status = 'timed_out' }
        elseif (-not $allOk) {
            $bad = @($runList | Where-Object { $_['status'] -ne 'ok' } | Select-Object -First 1)
            if ($bad.Count -gt 0) { $status = [string]$bad[0]['status'] } else { $status = 'error' }
        }
        else { $status = 'ok' }
    }
    $maxRam = 0.0
    foreach ($v in $rams) { if ($v -gt $maxRam) { $maxRam = $v } }
    $minWall = $null; $maxWall = $null; $minCpu = $null
    if ($walls.Count -gt 0) {
        $minWall = ($walls | Measure-Object -Minimum).Minimum
        $maxWall = ($walls | Measure-Object -Maximum).Maximum
        $minCpu = ($cpus | Measure-Object -Minimum).Minimum
    }
    return [ordered]@{
        status = $status
        iterations = $Iterations
        warmup_runs = 1
        timeout_seconds = $TimeoutSeconds
        all_ok = $allOk
        any_timed_out = $anyTimeout
        exit_codes = @($exitCodes)
        wall_ms_median = Round2 (Get-Median ([double[]]$walls))
        wall_ms_min = Round2 $minWall
        wall_ms_max = Round2 $maxWall
        cpu_ms_median = Round2 (Get-Median ([double[]]$cpus))
        cpu_ms_min = Round2 $minCpu
        peak_ram_mb_median = Round2 (Get-Median ([double[]]$rams))
        peak_ram_mb_max = Round2 $maxRam
        measured_runs = $okRuns.Count
        warmup = $Warmup
        runs = @($runList)
    }
}

function Invoke-Operation {
    param(
        [string]$FileName,
        [string]$WorkingDir,
        [string[]]$Arguments,
        [int]$Iters,
        [int]$TimeoutSec,
        [scriptblock]$Prepare = $null
    )
    $argLine = Join-CommandArgs $Arguments
    $timeoutMs = $TimeoutSec * 1000
    if ($null -ne $Prepare) { & $Prepare }
    $warmup = Invoke-Measured -FileName $FileName -ArgLine $argLine -WorkingDir $WorkingDir -TimeoutMs $timeoutMs
    $runs = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt $Iters; $i++) {
        if ($null -ne $Prepare) { & $Prepare }
        $m = Invoke-Measured -FileName $FileName -ArgLine $argLine -WorkingDir $WorkingDir -TimeoutMs $timeoutMs
        [void]$runs.Add($m)
    }
    return Summarize-Op -Runs @($runs.ToArray()) -Warmup $warmup -Iterations $Iters -TimeoutSeconds $TimeoutSec
}

# ---------------------------------------------------------------------------
# Hardware and toolchain summary
# ---------------------------------------------------------------------------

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

$buildMode = 'unknown'
$markerPath = $exeFull + '.buildmode'
if (Test-Path -LiteralPath $markerPath -PathType Leaf) {
    try { $buildMode = (Get-Content -LiteralPath $markerPath -Raw).Trim() } catch { }
}

$bloodVersion = 'unknown'
try {
    $bloodExe = 'C:\Users\rober\blood-win\blood.exe'
    if (Test-Path -LiteralPath $bloodExe -PathType Leaf) {
        $bv = & $bloodExe --version 2>$null
        if ($bv) { $bloodVersion = (($bv | Select-Object -First 1) -as [string]).Trim() }
    }
} catch { }

# Python / openpyxl version
$pythonExe = ''
$pythonVersion = 'unknown'
$openpyxlVersion = 'unknown'
$openpyxlAvailable = $false
$pyCmd = Get-Command python -ErrorAction SilentlyContinue
if ($null -ne $pyCmd) { $pythonExe = [string]$pyCmd.Source }
if ($pythonExe) {
    $verLine = ''
    try {
        $verLine = (& $pythonExe -c "import sys, openpyxl; print(sys.version.split()[0] + '|' + openpyxl.__version__)" 2>$null)
    } catch { }
    if ($verLine -match '^(.+)\|(.+)$') {
        $pythonVersion = $Matches[1].Trim()
        $openpyxlVersion = $Matches[2].Trim()
        $openpyxlAvailable = $true
    }
}

# LibreOffice auto-detect
$sofficePath = ''
$sofficeCmd = Get-Command soffice -ErrorAction SilentlyContinue
if ($null -ne $sofficeCmd) { $sofficePath = [string]$sofficeCmd.Source }
if (-not $sofficePath) {
    foreach ($cand in @('C:\Program Files\LibreOffice\program\soffice.exe', 'C:\Program Files (x86)\LibreOffice\program\soffice.exe')) {
        if (Test-Path -LiteralPath $cand -PathType Leaf) { $sofficePath = $cand; break }
    }
}
$libreoffice = [ordered]@{
    status = if ($sofficePath) { 'detected_not_run' } else { 'skipped_not_installed' }
    executable = if ($sofficePath) { $sofficePath } else { $null }
    note = if ($sofficePath) { 'soffice detected; headless run not part of this execution' } else { 'soffice not installed or not on PATH' }
}

# Desktop COM baseline resolution (neutral ProgID derivation from registered .xlsx handler)
function Resolve-ComHostProcessName([string]$progId) {
    try {
        $clsid = [string](Get-ItemProperty -LiteralPath ('Registry::HKEY_CLASSES_ROOT\' + $progId + '\CLSID') -ErrorAction Stop).'(default)'
        if ([string]::IsNullOrWhiteSpace($clsid)) { return '' }
        $ls = [string](Get-ItemProperty -LiteralPath ('Registry::HKEY_CLASSES_ROOT\CLSID\' + $clsid + '\LocalServer32') -ErrorAction Stop).'(default)'
        if ([string]::IsNullOrWhiteSpace($ls)) { return '' }
        $exe = ''
        $lsTrim = $ls.Trim()
        if ($lsTrim -match '^"([^"]+)"') {
            $exe = $Matches[1]
        }
        elseif ($lsTrim -match '(?i)^(.*?\.exe)(\s|$)') {
            $exe = $Matches[1]
        }
        else {
            $exe = ($lsTrim -split '\s+')[0]
        }
        if ([string]::IsNullOrWhiteSpace($exe)) { return '' }
        return [System.IO.Path]::GetFileNameWithoutExtension($exe)
    } catch {
        return ''
    }
}

$comStatus = 'skipped_not_registered'
$comSource = ''
$comProgResolved = ''
$comHostProcName = ''
$comSkipReason = ''
if ($SkipCom) {
    $comStatus = 'skipped_by_flag'
    $comSkipReason = '-SkipCom specified'
}
else {
    if (-not [string]::IsNullOrWhiteSpace($ComProgId)) {
        $comProgResolved = $ComProgId.Trim()
        $comSource = 'parameter'
    }
    else {
        $assoc = ''
        try {
            $assoc = [string](Get-ItemProperty -Path 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Classes\.xlsx' -ErrorAction Stop).'(default)'
        } catch { }
        if ([string]::IsNullOrWhiteSpace($assoc)) {
            try {
                $assoc = [string](Get-ItemProperty -Path 'Registry::HKEY_CLASSES_ROOT\.xlsx' -ErrorAction Stop).'(default)'
            } catch { }
        }
        $comSource = 'registry .xlsx handler'
        if (-not [string]::IsNullOrWhiteSpace($assoc)) {
            if ($assoc -match '^([^.]+)\.') { $comProgResolved = $Matches[1] + '.Application' }
            else { $comProgResolved = $assoc }
        }
    }
    if ([string]::IsNullOrWhiteSpace($comProgResolved)) {
        $comStatus = 'skipped_not_registered'
        $comSkipReason = 'no .xlsx COM handler registered'
    }
    elseif (-not (Test-Path -LiteralPath ('Registry::HKEY_CLASSES_ROOT\' + $comProgResolved) -ErrorAction SilentlyContinue)) {
        $comStatus = 'skipped_not_registered'
        $comSkipReason = ('ProgID not registered: ' + $comProgResolved)
    }
    else {
        $comHostProcName = Resolve-ComHostProcessName $comProgResolved
        $comStatus = 'available'
    }
}

# Track pre-existing product/COM host processes so we can prove zero orphans.
$trackedNames = @('hemo', 'Hemogrid')
if ($comHostProcName) { $trackedNames += $comHostProcName }
$trackedNames = @($trackedNames | Select-Object -Unique)

function Get-TrackedLogicalName([string]$pname) {
    if ($pname -eq 'hemo') { return 'hemogrid_cli' }
    if ($pname -eq 'Hemogrid') { return 'hemogrid_ui' }
    return 'xlsx_com_host'
}
$preTrackedIds = @{}
foreach ($name in $trackedNames) {
    $ids = @()
    try {
        $ids = @(Get-Process -Name $name -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Id)
    } catch { }
    $preTrackedIds[$name] = @($ids)
}

function Get-NewProcessIds([string]$name, [int[]]$preIds) {
    $out = @()
    try {
        $procs = @(Get-Process -Name $name -ErrorAction SilentlyContinue)
        foreach ($p in $procs) {
            if ($preIds -notcontains $p.Id) { $out += [int]$p.Id }
        }
    } catch { }
    return @($out)
}

# ---------------------------------------------------------------------------
# Catalog and metadata
# ---------------------------------------------------------------------------

$catalog = @(
    @{ key = 'w1'; name = 'w1_small_model'; description = 'Small 12-month multi-sheet model (~1,000 cells, ~350 formulas, 3 sheets)' },
    @{ key = 'w2'; name = 'w2_medium_model'; description = 'Medium 4-sheet model (~10,000 cells, ~2,500 formulas, 500+ range formulas)' },
    @{ key = 'w3'; name = 'w3_large_dataset'; description = 'Large 25k-row dataset (~100,000 cells + 250 rollup formulas, 2 sheets)' },
    @{ key = 'w4'; name = 'w4_deep_chain'; description = 'Deep 5,000-formula dependency chain + 200 range subscriptions' }
)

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
        if ($t -eq $entry.key -or $t -eq $entry.name.ToLowerInvariant() -or $t -eq ($entry.name + '.grid') -or $t -eq ($entry.name + '.xlsx')) {
            $hit = $true
            break
        }
    }
    if ($hit) { $selected += $entry }
}
if ($selected.Count -eq 0) {
    throw ("No workbooks matched filter: " + ($filterTokens -join ', ') + ". Valid keys: w1, w2, w3, w4.")
}

if (-not (Test-Path -LiteralPath $metadataFull -PathType Leaf)) {
    throw "Metadata not found: $metadataFull. Run 'python benchmarks\generate_xlsx_workbooks.py' first."
}
function ConvertTo-OrderedHashtable($obj) {
    if ($null -eq $obj) { return $null }
    if ($obj -is [System.Collections.IDictionary]) {
        $out = [ordered]@{}
        foreach ($k in @($obj.Keys)) { $out[[string]$k] = ConvertTo-OrderedHashtable $obj[$k] }
        return $out
    }
    if ($obj -is [System.Management.Automation.PSCustomObject]) {
        $out = [ordered]@{}
        foreach ($prop in $obj.PSObject.Properties) { $out[$prop.Name] = ConvertTo-OrderedHashtable $prop.Value }
        return $out
    }
    if (($obj -is [System.Collections.IEnumerable]) -and -not ($obj -is [string])) {
        $arr = @()
        foreach ($item in $obj) { $arr += (ConvertTo-OrderedHashtable $item) }
        return ,$arr
    }
    return $obj
}

$metaDoc = Get-Content -LiteralPath $metadataFull -Raw | ConvertFrom-Json
$metaByKey = @{}
foreach ($m in @($metaDoc.workbooks)) {
    $metaByKey[[string]$m.key] = ConvertTo-OrderedHashtable $m
}
foreach ($entry in $selected) {
    $hemoPath = Join-Path $workbooksDir ($entry.name + '.grid')
    $xlsxPath = Join-Path $workbooksDir ($entry.name + '.xlsx')
    if (-not (Test-Path -LiteralPath $hemoPath -PathType Leaf)) {
        throw "Workbook not found: $hemoPath. Run benchmarks\generate_workbooks.ps1 first."
    }
    if (-not (Test-Path -LiteralPath $xlsxPath -PathType Leaf)) {
        throw "Workbook not found: $xlsxPath. Run 'python benchmarks\generate_xlsx_workbooks.py' first."
    }
    if (-not $metaByKey.ContainsKey($entry.key)) {
        throw "Metadata missing workbook key '$($entry.key)'. Re-run 'python benchmarks\generate_xlsx_workbooks.py'."
    }
}

$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('hemogrid_p17b_' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null

# Runtime helper scripts (temp only)
$pythonWorkerPath = Join-Path $tempRoot 'openpyxl_worker.py'
$pythonWorkerSource = @'
import json
import sys


def main():
    mode = sys.argv[1]
    src = sys.argv[2]
    from openpyxl import load_workbook

    if mode == "cold_read":
        wb = load_workbook(src, data_only=False, read_only=False)
        names = list(wb.sheetnames)
        ws = wb[names[0]]
        val = ws["A1"].value
        print(json.dumps({
            "ok": True,
            "mode": mode,
            "sheet_count": len(names),
            "first_sheet": names[0],
            "a1": "" if val is None else str(val),
            "recalculates_formulas": False,
        }))
        return 0
    if mode == "mutate_save":
        dest = sys.argv[3]
        wb = load_workbook(src, data_only=False, read_only=False)
        names = list(wb.sheetnames)
        ws = wb[names[0]]
        ws["A1"] = 999
        wb.save(dest)
        print(json.dumps({
            "ok": True,
            "mode": mode,
            "sheet_count": len(names),
            "recalculates_formulas": False,
        }))
        return 0
    print(json.dumps({"ok": False, "error": "unknown mode: " + mode}))
    return 2


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(json.dumps({"ok": False, "error": type(exc).__name__ + ": " + str(exc)}))
        raise SystemExit(1)
'@
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($pythonWorkerPath, $pythonWorkerSource, $utf8NoBom)

$comWorkerPath = Join-Path $tempRoot 'com_worker.ps1'
$comWorkerSource = @'
param(
    [string]$ProgId,
    [string]$Path,
    [string]$Mode,
    [string]$HostPidFile,
    [string]$HostProcName,
    [string]$PreHostPids
)

$ErrorActionPreference = 'Stop'

$result = [ordered]@{
    status = 'ok'
    phase_error = ''
    op_wall_ms = $null
    lifecycle_wall_ms = $null
    com_host_pid = $null
    com_host_peak_ws_mb = $null
    com_host_cpu_ms = $null
}

$preIds = @()
if (-not [string]::IsNullOrWhiteSpace($PreHostPids)) {
    foreach ($piece in ($PreHostPids -split ',')) {
        $t = $piece.Trim()
        if ($t -match '^\d+$') { $preIds += [int]$t }
    }
}

$xl = $null
$wbs = $null
$wb = $null
$wss = $null
$ws = $null
$rng = $null
$hostPid = 0
$opSw = [System.Diagnostics.Stopwatch]::StartNew()
$lifeSw = [System.Diagnostics.Stopwatch]::StartNew()

try {
    $xl = New-Object -ComObject $ProgId

    # Identify the COM server process spawned for this isolated instance.
    if ($HostProcName) {
        $deadline = [DateTime]::UtcNow.AddSeconds(10)
        while ([DateTime]::UtcNow -lt $deadline) {
            $cands = @()
            try {
                $cands = @(Get-Process -Name $HostProcName -ErrorAction SilentlyContinue | Where-Object { $preIds -notcontains $_.Id })
            } catch { }
            if ($cands.Count -gt 0) {
                $picked = $null
                try { $picked = $cands | Sort-Object StartTime -Descending | Select-Object -First 1 } catch { $picked = $cands[0] }
                if ($null -ne $picked) {
                    $hostPid = [int]$picked.Id
                    break
                }
            }
            Start-Sleep -Milliseconds 100
        }
        if ($hostPid -gt 0 -and -not [string]::IsNullOrWhiteSpace($HostPidFile)) {
            try { [System.IO.File]::WriteAllText($HostPidFile, [string]$hostPid, (New-Object System.Text.UTF8Encoding($false))) } catch { }
        }
    }

    try { $xl.Visible = $false } catch { }
    try { $xl.DisplayAlerts = $false } catch { }
    try { $xl.ScreenUpdating = $false } catch { }
    try { $xl.EnableEvents = $false } catch { }
    try { $xl.AskToUpdateLinks = $false } catch { }

    $wbs = $xl.Workbooks
    if ($Mode -eq 'cold') {
        $wb = $wbs.Open($Path, 0, $true)
        $xl.CalculateFull()
        $wss = $wb.Worksheets
        $ws = $wss.Item(1)
        $rng = $ws.Range('A1')
        $null = $rng.Value2
        [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($rng)
        $rng = $null
    }
    elseif ($Mode -eq 'mutate') {
        $wb = $wbs.Open($Path, 0, $false)
        $xl.CalculateFull()
        $wss = $wb.Worksheets
        $ws = $wss.Item(1)
        $rng = $ws.Range('A1')
        $rng.Value2 = 999
        [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($rng)
        $rng = $null
        $xl.CalculateFull()
        $wb.Save()
    }
    else {
        throw ("unknown COM worker mode: " + $Mode)
    }

    [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($ws)
    $ws = $null
    [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($wss)
    $wss = $null
    $wb.Close($false)
    [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($wb)
    $wb = $null
    [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($wbs)
    $wbs = $null

    $opSw.Stop()
    $result.op_wall_ms = [Math]::Round($opSw.Elapsed.TotalMilliseconds, 2)

    if ($hostPid -gt 0) {
        $result.com_host_pid = $hostPid
        try {
            $hp = Get-Process -Id $hostPid -ErrorAction SilentlyContinue
            if ($null -ne $hp) {
                try { $hp.Refresh() } catch { }
                try { $result.com_host_peak_ws_mb = [Math]::Round([double]$hp.PeakWorkingSet64 / 1MB, 2) } catch { }
                try { $result.com_host_cpu_ms = [Math]::Round([double]$hp.TotalProcessorTime.TotalMilliseconds, 2) } catch { }
            }
        } catch { }
    }
}
catch {
    $opSw.Stop()
    $result.status = 'error'
    $result.phase_error = [string]$_.Exception.Message
}
finally {
    if ($null -ne $rng) { try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($rng) } catch { }; $rng = $null }
    if ($null -ne $ws) { try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($ws) } catch { }; $ws = $null }
    if ($null -ne $wss) { try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($wss) } catch { }; $wss = $null }
    if ($null -ne $wb) {
        try { $wb.Close($false) } catch { }
        try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($wb) } catch { }
        $wb = $null
    }
    if ($null -ne $wbs) { try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($wbs) } catch { }; $wbs = $null }
    if ($null -ne $xl) {
        try { $xl.Quit() } catch { }
        try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($xl) } catch { }
        $xl = $null
    }
    [GC]::Collect()
    if ($hostPid -gt 0) {
        $waitDeadline = [DateTime]::UtcNow.AddMilliseconds(2000)
        while ([DateTime]::UtcNow -lt $waitDeadline) {
            $still = Get-Process -Id $hostPid -ErrorAction SilentlyContinue
            if ($null -eq $still) { break }
            Start-Sleep -Milliseconds 100
        }
    }
    $lifeSw.Stop()
    $result.lifecycle_wall_ms = [Math]::Round($lifeSw.Elapsed.TotalMilliseconds, 2)
}

[Console]::WriteLine(($result | ConvertTo-Json -Compress))
[Console]::Out.Flush()
# Windows PowerShell can linger ~60 s on COM teardown after the script ends;
# the COM objects and workbook are already closed/released, so exit directly.
[Environment]::Exit(0)
'@
[System.IO.File]::WriteAllText($comWorkerPath, $comWorkerSource, $utf8NoBom)

$orphanCleanupCount = 0
$comRunCounter = 0

function Wait-And-Cleanup-ComHost {
    param(
        [string]$HostProcName,
        [int[]]$PreIds,
        [int]$HostPid,
        [int]$GraceMs = 5000
    )
    $killed = 0
    if ($HostPid -gt 0) {
        $deadline = [DateTime]::UtcNow.AddMilliseconds($GraceMs)
        while ([DateTime]::UtcNow -lt $deadline) {
            $p = Get-Process -Id $HostPid -ErrorAction SilentlyContinue
            if ($null -eq $p) { break }
            Start-Sleep -Milliseconds 100
        }
    }
    $targets = @()
    if ($HostProcName) {
        $targets += @(Get-Process -Name $HostProcName -ErrorAction SilentlyContinue | Where-Object { $PreIds -notcontains $_.Id })
    }
    if ($HostPid -gt 0) {
        $tp = Get-Process -Id $HostPid -ErrorAction SilentlyContinue
        if ($null -ne $tp -and -not (@($targets) | Where-Object { $_.Id -eq $HostPid })) {
            $targets += $tp
        }
    }
    foreach ($tp in @($targets)) {
        try {
            Stop-Process -Id $tp.Id -Force -ErrorAction Stop
            $killed++
        } catch { }
    }
    if ($killed -gt 0) { Start-Sleep -Milliseconds 150 }
    $remaining = 0
    if ($HostProcName) {
        $remaining = @(Get-Process -Name $HostProcName -ErrorAction SilentlyContinue | Where-Object { $PreIds -notcontains $_.Id }).Count
    }
    return [ordered]@{ killed = $killed; remaining = $remaining }
}

function Invoke-ComRun {
    param(
        [string]$ProgId,
        [string]$HostProcName,
        [string]$Mode,
        [string]$SourcePath,
        [string]$DestPath,
        [scriptblock]$Prepare,
        [int]$TimeoutSec
    )
    $script:comRunCounter++
    $pidFile = Join-Path $tempRoot ('com_host_' + $script:comRunCounter + '.pid')
    if (Test-Path -LiteralPath $pidFile) { Remove-Item -LiteralPath $pidFile -Force -ErrorAction SilentlyContinue }
    $preIds = @()
    if ($HostProcName) {
        try { $preIds = @(Get-Process -Name $HostProcName -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Id) } catch { }
    }
    if ($null -ne $Prepare) { & $Prepare }
    $target = if ($Mode -eq 'mutate') { $DestPath } else { $SourcePath }
    $preText = ($preIds | ForEach-Object { [string]$_ }) -join ','
    $args = @(
        '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
        '-File', $comWorkerPath,
        '-ProgId', $ProgId,
        '-Path', $target,
        '-Mode', $Mode,
        '-HostPidFile', $pidFile,
        '-HostProcName', $HostProcName,
        '-PreHostPids', $preText
    )
    $argLine = Join-CommandArgs $args
    $r = [ComparePerfRunner]::Run('powershell.exe', $argLine, $repoRoot, ($TimeoutSec * 1000))

    $worker = Parse-LastJsonObject ([string]$r.StdoutText)
    $hostPid = 0
    if ($null -ne $worker -and $null -ne $worker.com_host_pid -and [int]$worker.com_host_pid -gt 0) {
        $hostPid = [int]$worker.com_host_pid
    }
    elseif (Test-Path -LiteralPath $pidFile -PathType Leaf) {
        $pidText = (Get-Content -LiteralPath $pidFile -Raw).Trim()
        if ($pidText -match '^\d+$') { $hostPid = [int]$pidText }
    }

    $cleanup = Wait-And-Cleanup-ComHost -HostProcName $HostProcName -PreIds ([int[]]$preIds) -HostPid $hostPid
    if ($cleanup['killed'] -gt 0) { $script:orphanCleanupCount += [int]$cleanup['killed'] }

    $driverWall = [Math]::Round([double]$r.WallMs, 2)
    $driverCpu = [Math]::Round([double]$r.CpuMs, 2)
    $driverPeak = [Math]::Round([double]$r.PeakRamBytes / 1MB, 2)
    $opWall = $null
    $cpu = $driverCpu
    $peak = $driverPeak
    $hostCpu = $null
    $hostPeak = $null
    $status = 'ok'
    $detail = ''
    $exitCode = $null
    if ($r.ExitCodeAvailable) { $exitCode = [int]$r.ExitCode }

    if ($r.TimedOut) {
        $status = 'timed_out'
        $detail = ('COM op exceeded ' + $TimeoutSec + 's timeout')
    }
    elseif ($null -eq $worker) {
        $status = 'error'
        $detail = ('worker produced no JSON; exit=' + [string]$exitCode + ' stderr=' + ([string]$r.StderrText).Trim())
    }
    elseif ([string]$worker.status -ne 'ok') {
        $status = 'error'
        $detail = [string]$worker.phase_error
    }
    else {
        if ($null -ne $worker.op_wall_ms) { $opWall = [Math]::Round([double]$worker.op_wall_ms, 2) }
        if ($null -ne $worker.com_host_cpu_ms) {
            $hostCpu = [Math]::Round([double]$worker.com_host_cpu_ms, 2)
            $cpu = [Math]::Round($driverCpu + [double]$hostCpu, 2)
        }
        if ($null -ne $worker.com_host_peak_ws_mb) {
            $hostPeak = [Math]::Round([double]$worker.com_host_peak_ws_mb, 2)
            if ([double]$hostPeak -gt [double]$peak) { $peak = $hostPeak }
        }
    }
    if ($null -eq $opWall) { $opWall = $driverWall }
    if ($status -ne 'ok') {
        return [ordered]@{
            status = $status
            detail = $detail
            wall_ms = $null
            cpu_ms = $null
            peak_ram_mb = $null
            timed_out = [bool]$r.TimedOut
            exit_code = $exitCode
            driver_process_wall_ms = $driverWall
            driver_process_cpu_ms = $driverCpu
            driver_process_peak_ram_mb = $driverPeak
            com_host_pid = if ($hostPid -gt 0) { $hostPid } else { $null }
            com_host_cpu_ms = $hostCpu
            com_host_peak_ram_mb = $hostPeak
            orphan_processes_cleaned_this_run = [int]$cleanup['killed']
            stderr_preview = ([string]$r.StderrText).Trim()
        }
    }
    return [ordered]@{
        status = 'ok'
        detail = ''
        wall_ms = $opWall
        cpu_ms = $cpu
        peak_ram_mb = $peak
        timed_out = $false
        exit_code = 0
        driver_process_wall_ms = $driverWall
        driver_process_cpu_ms = $driverCpu
        driver_process_peak_ram_mb = $driverPeak
        com_host_pid = if ($hostPid -gt 0) { $hostPid } else { $null }
        com_host_cpu_ms = $hostCpu
        com_host_peak_ram_mb = $hostPeak
        orphan_processes_cleaned_this_run = [int]$cleanup['killed']
        stderr_preview = ''
    }
}

function Invoke-ComOperation {
    param(
        [string]$ProgId,
        [string]$HostProcName,
        [string]$Mode,
        [string]$SourcePath,
        [string]$DestPath,
        [scriptblock]$Prepare = $null,
        [int]$Iters,
        [int]$TimeoutSec
    )
    $warmup = Invoke-ComRun -ProgId $ProgId -HostProcName $HostProcName -Mode $Mode -SourcePath $SourcePath -DestPath $DestPath -Prepare $Prepare -TimeoutSec $TimeoutSec
    if ($warmup['status'] -ne 'ok') {
        $skipStatus = 'warmup_' + [string]$warmup['status']
        $summary = Summarize-Op -Runs @() -Warmup $warmup -Iterations $Iters -TimeoutSeconds $TimeoutSec -StatusOverride $skipStatus
        $summary['detail'] = [string]$warmup['detail']
        return $summary
    }
    $runs = New-Object System.Collections.ArrayList
    $anyBad = $false
    for ($i = 0; $i -lt $Iters; $i++) {
        $m = Invoke-ComRun -ProgId $ProgId -HostProcName $HostProcName -Mode $Mode -SourcePath $SourcePath -DestPath $DestPath -Prepare $Prepare -TimeoutSec $TimeoutSec
        [void]$runs.Add($m)
        if ($m['status'] -ne 'ok') { $anyBad = $true; break }
    }
    $override = ''
    if ($anyBad) {
        $last = $runs[$runs.Count - 1]
        $override = 'partial_' + [string]$last['status']
    }
    $summary = Summarize-Op -Runs @($runs.ToArray()) -Warmup $warmup -Iterations $Iters -TimeoutSeconds $TimeoutSec -StatusOverride $override
    $summary['detail'] = ''
    return $summary
}

function New-SkippedComOp([string]$reason, [int]$Iters, [int]$TimeoutSec) {
    return [ordered]@{
        status = ('skipped_' + $reason)
        iterations = $Iters
        warmup_runs = 1
        timeout_seconds = $TimeoutSec
        all_ok = $false
        any_timed_out = $false
        exit_codes = @()
        wall_ms_median = $null
        wall_ms_min = $null
        wall_ms_max = $null
        cpu_ms_median = $null
        cpu_ms_min = $null
        peak_ram_mb_median = $null
        peak_ram_mb_max = $null
        measured_runs = 0
        warmup = $null
        runs = @()
    }
}

# ---------------------------------------------------------------------------
# Pillar 2 reliability checks
# ---------------------------------------------------------------------------

function Invoke-HemoSimple {
    param(
        [string[]]$Arguments,
        [int]$TimeoutSec = 60
    )
    $argLine = Join-CommandArgs $Arguments
    $r = [ComparePerfRunner]::Run($exeFull, $argLine, $repoRoot, ($TimeoutSec * 1000))
    $exitCode = $null
    if ($r.ExitCodeAvailable) { $exitCode = [int]$r.ExitCode }
    return [ordered]@{
        exit_code = $exitCode
        timed_out = [bool]$r.TimedOut
        stdout = [string]$r.StdoutText
        stderr = [string]$r.StderrText
    }
}

function Invoke-ReliabilityChecks {
    param(
        [string]$HemoExe,
        [string]$WorkbooksDir,
        [string]$TempDir
    )
    $w1 = Join-Path $WorkbooksDir 'w1_small_model.grid'
    $w4 = Join-Path $WorkbooksDir 'w4_deep_chain.grid'
    $checks = @()

    # 1. Revision conflict protection --------------------------------------
    $revOk = $false
    $revDetails = [ordered]@{}
    try {
        $w4OrigText = [System.IO.File]::ReadAllText($w4)
        $externalText = $w4OrigText.Replace("A1: number 1`n", "A1: number 2`n")
        if ($externalText -eq $w4OrigText) { throw 'could not prepare external edit text' }
        $conflictFile = Join-Path $TempDir 'p17b_revision_conflict.grid'
        $scriptPath = Join-Path $TempDir 'p17b_revision_script.txt'
        $scriptLines = @()
        for ($i = 0; $i -lt 20; $i++) { $scriptLines += ('set A1 ' + $i) }
        [System.IO.File]::WriteAllText($scriptPath, (($scriptLines -join "`n") + "`n"), $utf8NoBom)

        $attempts = 0
        $lastExit = $null
        $lastCodes = @()
        $observed = $false
        $attemptDelays = @(500, 700, 900)
        for ($attempt = 0; $attempt -lt $attemptDelays.Count; $attempt++) {
            $attempts = $attempt + 1
            Copy-Item -LiteralPath $w4 -Destination $conflictFile -Force
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $HemoExe
            $psi.Arguments = Join-CommandArgs @('mutate', $conflictFile, '--script', $scriptPath)
            $psi.WorkingDirectory = $repoRoot
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = New-Object System.Diagnostics.Process
            $p.StartInfo = $psi
            [void]$p.Start()
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            Start-Sleep -Milliseconds $attemptDelays[$attempt]
            [System.IO.File]::WriteAllText($conflictFile, $externalText, $utf8NoBom)
            $finished = $p.WaitForExit(30000)
            if (-not $finished) { try { $p.Kill() } catch { } }
            $outText = ''
            $errText = ''
            try { $outText = $outTask.Result } catch { }
            try { $errText = $errTask.Result } catch { }
            if ($finished) { $lastExit = [int]$p.ExitCode }
            else { $lastExit = $null }
            $lastCodes = @(Get-DiagnosticCodes $errText)
            $fileNow = [System.IO.File]::ReadAllText($conflictFile)
            $fileIntact = ($fileNow -ceq $externalText)
            if ($finished -and $lastExit -eq 3 -and ($lastCodes -contains 'E_REVISION_CONFLICT') -and $fileIntact) {
                $observed = $true
                $revDetails['file_unchanged'] = $true
                break
            }
            $revDetails['file_unchanged'] = $fileIntact
            try { $p.Dispose() } catch { }
            if ($observed) { break }
        }
        $checkAfter = Invoke-HemoSimple -Arguments @('check', $conflictFile) -TimeoutSec 30
        $validAfter = ($checkAfter['exit_code'] -eq 0 -and -not $checkAfter['timed_out'])
        $revDetails['scenario'] = 'External edit during hemo mutate --script on w4 copy'
        $revDetails['attempts'] = $attempts
        $revDetails['exit_code'] = $lastExit
        $revDetails['diagnostic_codes'] = @($lastCodes | Select-Object -Unique)
        $revDetails['file_unchanged'] = ($null -ne $revDetails['file_unchanged'] -and [bool]$revDetails['file_unchanged'])
        $revDetails['valid_after'] = $validAfter
        $revOk = ($observed -and $validAfter)
    }
    catch {
        $revDetails['error'] = [string]$_.Exception.Message
    }
    $checks += [ordered]@{
        id = 'revision_conflict'
        name = 'Revision conflict protection'
        expected = 'exit 3 (E_REVISION_CONFLICT), file intact'
        passed = [bool]$revOk
        details = $revDetails
    }

    # 2. Malformed formula rejection --------------------------------------
    $malOk = $false
    $malDetails = [ordered]@{}
    try {
        $malFile = Join-Path $TempDir 'p17b_malformed_formula.grid'
        Copy-Item -LiteralPath $w1 -Destination $malFile -Force
        $hashBefore = Get-FileSha256 $malFile
        $res = Invoke-HemoSimple -Arguments @('mutate', $malFile, '--cmd', 'set A1 =SUM(') -TimeoutSec 30
        $codes = @(Get-DiagnosticCodes $res['stderr'])
        $hashAfter = Get-FileSha256 $malFile
        $checkAfter = Invoke-HemoSimple -Arguments @('check', $malFile) -TimeoutSec 30
        $malDetails['scenario'] = 'hemo mutate --cmd "set A1 =SUM(" on w1 copy'
        $malDetails['exit_code'] = $res['exit_code']
        $malDetails['timed_out'] = $res['timed_out']
        $malDetails['diagnostic_codes'] = @($codes | Select-Object -Unique)
        $malDetails['file_unchanged'] = ($hashBefore -eq $hashAfter)
        $malDetails['valid_after'] = ($checkAfter['exit_code'] -eq 0 -and -not $checkAfter['timed_out'])
        $malOk = (
            $res['exit_code'] -eq 1 -and
            -not $res['timed_out'] -and
            ($codes -contains 'E_FORMULA_SYNTAX') -and
            ($hashBefore -eq $hashAfter) -and
            ($checkAfter['exit_code'] -eq 0)
        )
    }
    catch {
        $malDetails['error'] = [string]$_.Exception.Message
    }
    $checks += [ordered]@{
        id = 'malformed_formula'
        name = 'Malformed formula rejection'
        expected = 'exit 1 (E_FORMULA_SYNTAX), prior valid file intact'
        passed = [bool]$malOk
        details = $malDetails
    }

    # 3. Deep cycle safety -------------------------------------------------
    $cycOk = $false
    $cycDetails = [ordered]@{}
    try {
        $cycFile = Join-Path $TempDir 'p17b_deep_cycle.grid'
        $w4Text = [System.IO.File]::ReadAllText($w4)
        $cycText = $w4Text.Replace("A1: number 1`n", "A1: formula `"=A5001`"`n")
        if ($cycText -eq $w4Text) { throw 'could not inject cycle into w4 copy' }
        [System.IO.File]::WriteAllText($cycFile, $cycText, $utf8NoBom)
        $checkCyc = Invoke-HemoSimple -Arguments @('check', $cycFile) -TimeoutSec 60
        $cycCodes = @(Get-DiagnosticCodes $checkCyc['stderr'])
        $cycDetails['scenario'] = '5,000-formula w4 chain closed into a cycle (A1 = =A5001)'
        $cycDetails['cycle_check_exit_code'] = $checkCyc['exit_code']
        $cycDetails['cycle_timed_out'] = $checkCyc['timed_out']
        $cycDetails['circular_diagnostic_occurrences'] = @($cycCodes | Where-Object { $_ -eq 'E_CIRCULAR_REF' }).Count
        $cycDetails['diagnostic_codes'] = @($cycCodes | Select-Object -Unique)
        $crashed = ($checkCyc['timed_out'] -or ($null -ne $checkCyc['exit_code'] -and [int]$checkCyc['exit_code'] -lt 0))
        $cycDetails['crashed'] = $crashed
        $fixRes = Invoke-HemoSimple -Arguments @('mutate', $cycFile, '--cmd', 'set A1 1') -TimeoutSec 60
        $cycDetails['recovery_mutate_exit_code'] = $fixRes['exit_code']
        $recheck = Invoke-HemoSimple -Arguments @('check', $cycFile) -TimeoutSec 60
        $cycDetails['recovery_check_exit_code'] = $recheck['exit_code']
        $cycOk = (
            $checkCyc['exit_code'] -eq 1 -and
            -not $checkCyc['timed_out'] -and
            ($cycCodes -contains 'E_CIRCULAR_REF') -and
            -not $cycDetails['crashed'] -and
            $fixRes['exit_code'] -eq 0 -and
            $recheck['exit_code'] -eq 0
        )
    }
    catch {
        $cycDetails['error'] = [string]$_.Exception.Message
    }
    $checks += [ordered]@{
        id = 'deep_cycle'
        name = 'Deep cycle safety'
        expected = 'exit 1 (E_CIRCULAR_REF), 0 crashes, clean recovery'
        passed = [bool]$cycOk
        details = $cycDetails
    }

    # 4. Zero stale cache --------------------------------------------------
    $staleOk = $false
    $staleDetails = [ordered]@{}
    try {
        $staleFile = Join-Path $TempDir 'p17b_zero_stale_cache.grid'
        Copy-Item -LiteralPath $w1 -Destination $staleFile -Force
        $read1 = Invoke-HemoSimple -Arguments @('read', $staleFile, '--range', 'B123') -TimeoutSec 30
        $env1 = Parse-LastJsonObject ([string]$read1['stdout'])
        $v1 = $null
        if ($null -ne $env1 -and $null -ne $env1.data -and $null -ne $env1.data.cells) {
            $cells1 = @($env1.data.cells)
            if ($cells1.Count -gt 0) {
                $cv = $cells1[0].value
                if ($null -ne $cv -and (@($cv.PSObject.Properties.Name) -contains 'value')) { $v1 = [double]$cv.value }
                else { $v1 = [double]$cv }
            }
        }
        $edit = Invoke-HemoSimple -Arguments @('mutate', $staleFile, '--cmd', 'set B2 0.99') -TimeoutSec 30
        $readInputs = Invoke-HemoSimple -Arguments @('read', $staleFile, '--range', 'B2:B13') -TimeoutSec 30
        $readDep = Invoke-HemoSimple -Arguments @('read', $staleFile, '--range', 'B123') -TimeoutSec 30
        $envIn = Parse-LastJsonObject ([string]$readInputs['stdout'])
        $envDep = Parse-LastJsonObject ([string]$readDep['stdout'])
        $sum = 0.0
        $n = 0
        if ($null -ne $envIn -and $null -ne $envIn.data -and $null -ne $envIn.data.cells) {
            foreach ($c in @($envIn.data.cells)) {
                $cv = $c.value
                if ($null -ne $cv -and (@($cv.PSObject.Properties.Name) -contains 'value')) { $sum += [double]$cv.value }
                else { $sum += [double]$cv }
                $n++
            }
        }
        $expected = if ($n -gt 0) { $sum / $n } else { $null }
        $got = $null
        if ($null -ne $envDep -and $null -ne $envDep.data -and $null -ne $envDep.data.cells) {
            $dc = @($envDep.data.cells)
            if ($dc.Count -gt 0) {
                $dv = $dc[0].value
                if ($null -ne $dv -and (@($dv.PSObject.Properties.Name) -contains 'value')) { $got = [double]$dv.value }
                else { $got = [double]$dv }
            }
        }
        $stale = $true
        if ($null -ne $expected -and $null -ne $got) {
            if ([Math]::Abs([double]$got - [double]$expected) -le 1e-9 -and [Math]::Abs([double]$got - [double]$v1) -gt 1e-9) {
                $stale = $false
            }
        }
        $staleDetails['scenario'] = 'External edit B2=0.99, immediate hemo read of dependent B123 (=AVERAGE(B2:B13))'
        $staleDetails['before_value'] = $v1
        $staleDetails['edit_exit_code'] = $edit['exit_code']
        $staleDetails['expected_value'] = $expected
        $staleDetails['observed_value'] = $got
        $staleDetails['input_cells_read'] = $n
        $staleDetails['stale_reads'] = if ($stale) { 1 } else { 0 }
        $staleOk = (-not $stale -and $edit['exit_code'] -eq 0 -and $readDep['exit_code'] -eq 0)
    }
    catch {
        $staleDetails['error'] = [string]$_.Exception.Message
    }
    $checks += [ordered]@{
        id = 'zero_stale_cache'
        name = 'Zero stale cache'
        expected = 'Immediate hemo read reflects updated dependent value (0 stale reads)'
        passed = [bool]$staleOk
        details = $staleDetails
    }

    return $checks
}

# ---------------------------------------------------------------------------
# Main measurement loop
# ---------------------------------------------------------------------------

$workbookResults = @()
$exitCode = 0
$errorMessage = ''
$reportTimestamp = [DateTime]::UtcNow.ToString('o')
$mainRunOk = $true

try {
    Write-Host 'Hemogrid head-to-head benchmark (P17B)'
    Write-Host ('  executable        : ' + $exeFull)
    Write-Host ('  build mode        : ' + $buildMode)
    Write-Host ('  python/openpyxl   : ' + $pythonVersion + ' / ' + $openpyxlVersion)
    Write-Host ('  COM baseline      : ' + $comStatus + $(if ($comProgResolved) { ' (' + $comProgResolved + ', host=' + $comHostProcName + ')' } else { '' }))
    Write-Host ('  LibreOffice       : ' + $libreoffice['status'])
    Write-Host ('  iterations        : ' + $Iterations + ' timed (+1 warmup per op)')
    Write-Host ('  timeout           : ' + $TimeoutSeconds + ' s per op')
    Write-Host ('  workbooks         : ' + (($selected | ForEach-Object { $_.name }) -join ', '))

    foreach ($entry in $selected) {
        $key = $entry.key
        $name = $entry.name
        $hemoPath = Join-Path $workbooksDir ($name + '.grid')
        $xlsxPath = Join-Path $workbooksDir ($name + '.xlsx')
        Write-Host ('Measuring ' + $name + ' ...')

        $ops = [ordered]@{}

        # 1. Hemogrid cold load + full recalc
        $ops['hemogrid_cold_check'] = Invoke-Operation -FileName $exeFull -WorkingDir $repoRoot -Arguments @('check', $hemoPath) -Iters $Iterations -TimeoutSec $TimeoutSeconds
        $ops['hemogrid_cold_check']['recalculates_formulas'] = $true

        # 2. Hemogrid cold load + single-cell edit + recalc + atomic save
        $mutateCopy = Join-Path $tempRoot ($name + '.mutate.grid')
        $prepareHemoCopy = {
            Copy-Item -LiteralPath $hemoPath -Destination $mutateCopy -Force
        }.GetNewClosure()
        $ops['hemogrid_mutate_save'] = Invoke-Operation -FileName $exeFull -WorkingDir $repoRoot -Arguments @('mutate', $mutateCopy, '--cmd', 'set A1 999') -Iters $Iterations -TimeoutSec $TimeoutSeconds -Prepare $prepareHemoCopy
        $ops['hemogrid_mutate_save']['recalculates_formulas'] = $true

        # 3. openpyxl load + read (no formula recalculation)
        if ($openpyxlAvailable) {
            $coldArgs = @($pythonWorkerPath, 'cold_read', $xlsxPath)
            $ops['openpyxl_cold_read'] = Invoke-Operation -FileName $pythonExe -WorkingDir $repoRoot -Arguments $coldArgs -Iters $Iterations -TimeoutSec $TimeoutSeconds
            $ops['openpyxl_cold_read']['recalculates_formulas'] = $false

            $pyDest = Join-Path $tempRoot ($name + '.openpyxl.out.xlsx')
            $preparePyDest = {
                if (Test-Path -LiteralPath $pyDest) { Remove-Item -LiteralPath $pyDest -Force -ErrorAction SilentlyContinue }
            }.GetNewClosure()
            $mutArgs = @($pythonWorkerPath, 'mutate_save', $xlsxPath, $pyDest)
            $ops['openpyxl_mutate_save'] = Invoke-Operation -FileName $pythonExe -WorkingDir $repoRoot -Arguments $mutArgs -Iters $Iterations -TimeoutSec $TimeoutSeconds -Prepare $preparePyDest
            $ops['openpyxl_mutate_save']['recalculates_formulas'] = $false
        }
        else {
            $ops['openpyxl_cold_read'] = New-SkippedComOp -reason 'not_installed' -Iters $Iterations -TimeoutSec $TimeoutSeconds
            $ops['openpyxl_cold_read']['recalculates_formulas'] = $false
            $ops['openpyxl_mutate_save'] = New-SkippedComOp -reason 'not_installed' -Iters $Iterations -TimeoutSec $TimeoutSeconds
            $ops['openpyxl_mutate_save']['recalculates_formulas'] = $false
        }

        # 4. Desktop COM baseline (cold open + CalculateFull, edit + recalc + save)
        if ($comStatus -eq 'available') {
            $ops['xlsx_com_cold_calc'] = Invoke-ComOperation -ProgId $comProgResolved -HostProcName $comHostProcName -Mode 'cold' -SourcePath $xlsxPath -DestPath '' -Prepare $null -Iters $Iterations -TimeoutSec $TimeoutSeconds
            $ops['xlsx_com_cold_calc']['recalculates_formulas'] = $true

            $comDest = Join-Path $tempRoot ($name + '.com.mutate.xlsx')
            $prepareComDest = {
                Copy-Item -LiteralPath $xlsxPath -Destination $comDest -Force
            }.GetNewClosure()
            $ops['xlsx_com_mutate_save'] = Invoke-ComOperation -ProgId $comProgResolved -HostProcName $comHostProcName -Mode 'mutate' -SourcePath $xlsxPath -DestPath $comDest -Prepare $prepareComDest -Iters $Iterations -TimeoutSec $TimeoutSeconds
            $ops['xlsx_com_mutate_save']['recalculates_formulas'] = $true
        }
        else {
            $skipReason = 'not_registered'
            if ($comStatus -eq 'skipped_by_flag') { $skipReason = 'by_flag' }
            $ops['xlsx_com_cold_calc'] = New-SkippedComOp -reason $skipReason -Iters $Iterations -TimeoutSec $TimeoutSeconds
            $ops['xlsx_com_cold_calc']['recalculates_formulas'] = $true
            $ops['xlsx_com_mutate_save'] = New-SkippedComOp -reason $skipReason -Iters $Iterations -TimeoutSec $TimeoutSeconds
            $ops['xlsx_com_mutate_save']['recalculates_formulas'] = $true
        }

        $coreIssues = @()
        foreach ($opName in @('hemogrid_cold_check', 'hemogrid_mutate_save', 'openpyxl_cold_read', 'openpyxl_mutate_save')) {
            $op = $ops[$opName]
            if ($op['status'] -ne 'ok') { $coreIssues += ($opName + ':' + $op['status']) }
        }
        if ($coreIssues.Count -gt 0) { $mainRunOk = $false }

        $meta = $metaByKey[$key]
        $wbResult = [ordered]@{
            key = $key
            name = $name
            description = $entry['description']
            hemo_file = $hemoPath
            xlsx_file = $xlsxPath
            file_metrics = [ordered]@{
                hemo_original_bytes = [long]$meta.hemo_original_bytes
                hemo_raw_bytes = [long]$meta.hemo_raw_bytes
                hemo_gzip_bytes = [long]$meta.hemo_gzip_bytes
                hemo_lines = [long]$meta.hemo_lines
                xlsx_bytes = [long]$meta.xlsx_bytes
                xlsx_zip_entries = [int]$meta.xlsx_zip_entries
                xlsx_xml_entries = [int]$meta.xlsx_xml_entries
                xlsx_unzipped_xml_bytes = [long]$meta.xlsx_unzipped_xml_bytes
                xlsx_unzipped_xml_chars = [long]$meta.xlsx_unzipped_xml_chars
            }
            structure = $meta.structure
            tokens = $meta.tokens
            diff = $meta.diff
            ops = $ops
            core_ops_ok = ($coreIssues.Count -eq 0)
            status = if ($coreIssues.Count -eq 0) { 'ok' } else { ($coreIssues -join '; ') }
        }
        $workbookResults += $wbResult
    }

    # Pillar 2 reliability matrix
    Write-Host 'Running Pillar 2 reliability checks ...'
    $reliabilityChecks = Invoke-ReliabilityChecks -HemoExe $exeFull -WorkbooksDir $workbooksDir -TempDir $tempRoot
    $passedCount = @($reliabilityChecks | Where-Object { $_['passed'] }).Count
    $totalCount = @($reliabilityChecks).Count

    # Final orphan verification (product + COM host processes)
    $postSnapshot = @{}
    $orphanKilledNow = 0
    $orphanRemaining = 0
    foreach ($pname in $trackedNames) {
        $preArr = @($preTrackedIds[$pname])
        $newIds = @(Get-NewProcessIds -name $pname -preIds ([int[]]$preArr))
        $postSnapshot[$pname] = @($newIds)
        foreach ($pid0 in $newIds) {
            try {
                Stop-Process -Id $pid0 -Force -ErrorAction Stop
                $orphanKilledNow++
            } catch { }
        }
    }
    Start-Sleep -Milliseconds 150
    foreach ($pname in $trackedNames) {
        $preArr = @($preTrackedIds[$pname])
        $remainingIds = @(Get-NewProcessIds -name $pname -preIds ([int[]]$preArr))
        $orphanRemaining += $remainingIds.Count
    }
    $totalOrphansCleaned = $orphanCleanupCount + $orphanKilledNow

    $hygiene = [ordered]@{
        tracked_processes = @()
        pre_existing_pids = [ordered]@{}
        new_processes_after_run = [ordered]@{}
        orphans_cleaned_during_com_ops = [int]$orphanCleanupCount
        orphans_killed_at_exit_check = [int]$orphanKilledNow
        orphans_total_cleaned = [int]$totalOrphansCleaned
        orphans_remaining = [int]$orphanRemaining
    }
    $trackedList = @()
    foreach ($pname in $trackedNames) {
        $logical = Get-TrackedLogicalName $pname
        $trackedList += [ordered]@{
            logical_name = $logical
            process_name = $pname
        }
        $hygiene.pre_existing_pids[$logical] = @($preTrackedIds[$pname])
        $hygiene.new_processes_after_run[$logical] = @($postSnapshot[$pname])
    }
    $hygiene['tracked_processes'] = @($trackedList)

    $report = [ordered]@{
        schema_version = 1
        timestamp = $reportTimestamp
        label = 'p17b_head_to_head'
        hardware = $hardware
        toolchain = [ordered]@{
            blood = $bloodVersion
            hemogrid_build_mode = $buildMode
            hemo_exe = $exeFull
            python = $pythonVersion
            openpyxl = $openpyxlVersion
            python_executable = $pythonExe
            metadata_generator = 'benchmarks/generate_xlsx_workbooks.py'
        }
        baselines = [ordered]@{
            hemogrid = [ordered]@{
                status = 'available'
                build_mode = $buildMode
                recalculates_formulas = $true
            }
            openpyxl = [ordered]@{
                status = if ($openpyxlAvailable) { 'available' } else { 'skipped_not_installed' }
                version = $openpyxlVersion
                recalculates_formulas = $false
                note = 'openpyxl parses/writes formulas but never recalculates; formula cells keep no fresh cached values'
            }
            xlsx_com = [ordered]@{
                status = $comStatus
                prog_id = if ($comProgResolved) { $comProgResolved } else { $null }
                prog_id_source = if ($comStatus -eq 'available') { $comSource } else { $null }
                host_process_name = if ($comHostProcName) { $comHostProcName } else { $null }
                recalculates_formulas = $true
                skip_reason = if ($comSkipReason) { $comSkipReason } else { $null }
                note = 'isolated COM instance per measurement (Visible=$false, DisplayAlerts=$false); wall time covers COM activation through workbook close; CPU combines driver + COM host; peak RAM is max(driver, COM host) peak working set'
            }
            libreoffice = $libreoffice
        }
        config = [ordered]@{
            iterations = $Iterations
            warmup_runs = 1
            timeout_seconds = $TimeoutSeconds
            workbooks_filter = @($filterTokens)
            metadata_json = $metadataFull
        }
        workbooks = @($workbookResults)
        reliability = [ordered]@{
            checks_total = $totalCount
            checks_passed = $passedCount
            all_passed = ($totalCount -gt 0 -and $passedCount -eq $totalCount)
            checks = @($reliabilityChecks)
        }
        hygiene = $hygiene
        limitations = @(
            'openpyxl cannot recalculate formulas; its baselines are reported with recalculates_formulas=false.',
            'COM baseline measures an isolated desktop spreadsheet automation instance through registry-derived ProgID; cold operations open read-only and edit operations run on fresh temp copies.',
            'LibreOffice Calc (soffice) is auto-detected; status is skipped_not_installed when absent.',
            'Token estimates use a deterministic chars/4 approximation reported alongside exact char/byte counts.',
            '.xlsx files are regenerated deterministically by benchmarks/generate_xlsx_workbooks.py; .xlsx 1-cell diffs use openpyxl load/save, which also refreshes docProps/core.xml.',
            'Windows process CPU time has scheduler-tick granularity; very short operations can report coarse CPU values.'
        )
    }

    # Write JSON atomically
    $json = ($report | ConvertTo-Json -Depth 20).Replace("`r`n", "`n")
    $tmpJson = $outJsonFull + '.tmp'
    [System.IO.File]::WriteAllText($tmpJson, $json + "`n", $utf8NoBom)
    Move-Item -LiteralPath $tmpJson -Destination $outJsonFull -Force

    # -----------------------------------------------------------------------
    # Markdown report
    # -----------------------------------------------------------------------
    $md = New-Object System.Collections.ArrayList

    function Add-Md([string]$line) { [void]$md.Add($line) }

    function Get-OpStatusText($op) {
        if ($null -eq $op) { return 'n/a' }
        $st = [string]$op['status']
        if ($st -eq 'ok') { return 'ok' }
        if ($st -eq 'skipped_by_flag') { return 'skipped (-SkipCom)' }
        if ($st -eq 'skipped_not_registered') { return 'skipped (not registered)' }
        if ($st -eq 'skipped_not_installed') { return 'skipped (not installed)' }
        return $st
    }

    Add-Md '# Hemogrid Head-to-Head System Performance & File-Size Benchmark (P17B)'
    Add-Md ''
    Add-Md ('Generated: ' + $reportTimestamp)
    Add-Md ''
    Add-Md '## Hardware & Toolchain'
    Add-Md ''
    Add-Md ('- **CPU:** ' + $hardware['cpu_name'] + ' (' + $hardware['logical_cores'] + ' logical cores)')
    Add-Md ('- **OS:** ' + $hardware['os_caption'] + ' ' + $hardware['os_version'] + ' (' + $hardware['os_architecture'] + '), ' + $hardware['total_ram_mb'] + ' MB RAM')
    Add-Md ('- **Hemogrid:** `hemo.exe` build mode `' + $buildMode + '`, Blood `' + $bloodVersion + '`')
    Add-Md ('- **Python / openpyxl:** Python ' + $pythonVersion + ', openpyxl ' + $openpyxlVersion + ' (does **not** recalculate formulas)')
    Add-Md ('- **Desktop COM baseline:** ' + $(if ($comStatus -eq 'available') { 'available via `' + $comProgResolved + '` (host `' + $comHostProcName + '`)' } else { $comStatus + $(if ($comSkipReason) { ' — ' + $comSkipReason } else { '' }) }))
    Add-Md ('- **LibreOffice Calc:** ' + $libreoffice['status'])
    Add-Md ('- **Iterations:** ' + $Iterations + ' timed runs + 1 warmup per operation, median reported; timeout guard ' + $TimeoutSeconds + ' s per op')
    Add-Md ''

    Add-Md '## Table 1: Cold Load + Full Recalc'
    Add-Md ''
    Add-Md '| Workbook | Baseline | Wall ms (median) | CPU ms (median) | Peak RAM MB (median) | Status / Notes |'
    Add-Md '|---|---|---:|---:|---:|---|'
    foreach ($wb in $workbookResults) {
        $o1 = $wb['ops']['hemogrid_cold_check']
        Add-Md ('| ' + $wb['name'] + ' | Hemogrid `hemo check` (release, full recalc) | ' + (Format-Inv $o1['wall_ms_median'] '0.0') + ' | ' + (Format-Inv $o1['cpu_ms_median'] '0.0') + ' | ' + (Format-Inv $o1['peak_ram_mb_median'] '0.0') + ' | ' + (Md-Escape (Get-OpStatusText $o1)) + ' |')
        $o2 = $wb['ops']['openpyxl_cold_read']
        Add-Md ('| ' + $wb['name'] + ' | openpyxl load + read (**no recalc**) | ' + (Format-Inv $o2['wall_ms_median'] '0.0') + ' | ' + (Format-Inv $o2['cpu_ms_median'] '0.0') + ' | ' + (Format-Inv $o2['peak_ram_mb_median'] '0.0') + ' | ' + (Md-Escape (Get-OpStatusText $o2)) + '; recalculates_formulas=false |')
        $o3 = $wb['ops']['xlsx_com_cold_calc']
        Add-Md ('| ' + $wb['name'] + ' | Desktop COM open + CalculateFull | ' + (Format-Inv $o3['wall_ms_median'] '0.0') + ' | ' + (Format-Inv $o3['cpu_ms_median'] '0.0') + ' | ' + (Format-Inv $o3['peak_ram_mb_median'] '0.0') + ' | ' + (Md-Escape (Get-OpStatusText $o3)) + $(if ($o3['detail']) { ' — ' + (Md-Escape ([string]$o3['detail'])) } else { '' }) + ' |')
    }
    Add-Md ''

    Add-Md '## Table 2: Single-Cell Edit + Recalc + Save'
    Add-Md ''
    Add-Md '| Workbook | Baseline | Wall ms (median) | CPU ms (median) | Peak RAM MB (median) | Status / Notes |'
    Add-Md '|---|---|---:|---:|---:|---|'
    foreach ($wb in $workbookResults) {
        $o1 = $wb['ops']['hemogrid_mutate_save']
        Add-Md ('| ' + $wb['name'] + ' | Hemogrid `hemo mutate --cmd "set A1 999"` | ' + (Format-Inv $o1['wall_ms_median'] '0.0') + ' | ' + (Format-Inv $o1['cpu_ms_median'] '0.0') + ' | ' + (Format-Inv $o1['peak_ram_mb_median'] '0.0') + ' | ' + (Md-Escape (Get-OpStatusText $o1)) + ' |')
        $o2 = $wb['ops']['openpyxl_mutate_save']
        Add-Md ('| ' + $wb['name'] + ' | openpyxl load + set A1=999 + save (**no recalc**) | ' + (Format-Inv $o2['wall_ms_median'] '0.0') + ' | ' + (Format-Inv $o2['cpu_ms_median'] '0.0') + ' | ' + (Format-Inv $o2['peak_ram_mb_median'] '0.0') + ' | ' + (Md-Escape (Get-OpStatusText $o2)) + '; recalculates_formulas=false |')
        $o3 = $wb['ops']['xlsx_com_mutate_save']
        Add-Md ('| ' + $wb['name'] + ' | Desktop COM set A1=999 + CalculateFull + save | ' + (Format-Inv $o3['wall_ms_median'] '0.0') + ' | ' + (Format-Inv $o3['cpu_ms_median'] '0.0') + ' | ' + (Format-Inv $o3['peak_ram_mb_median'] '0.0') + ' | ' + (Md-Escape (Get-OpStatusText $o3)) + $(if ($o3['detail']) { ' — ' + (Md-Escape ([string]$o3['detail'])) } else { '' }) + ' |')
    }
    Add-Md ''

    Add-Md '## Table 3: File Size, XML Bloat & LLM Token Footprint'
    Add-Md ''
    Add-Md '| Workbook | .grid raw KB | .grid gzip KB | .xlsx zip KB | .xlsx unzipped XML KB | XML / .grid raw | Tokens .grid raw | Tokens .xlsx XML | Tokens `read --compact` 50-row slice | 1-cell diff (.grid vs .xlsx) |'
    Add-Md '|---|---:|---:|---:|---:|---:|---:|---:|---:|---|'
    foreach ($wb in $workbookResults) {
        $fm = $wb['file_metrics']
        $tk = $wb['tokens']
        $df = $wb['diff']
        $hemoKb = ([double]$fm['hemo_raw_bytes']) / 1024.0
        $hemoGzKb = ([double]$fm['hemo_gzip_bytes']) / 1024.0
        $xlsxKb = ([double]$fm['xlsx_bytes']) / 1024.0
        $xmlKb = ([double]$fm['xlsx_unzipped_xml_bytes']) / 1024.0
        $ratio = if ([double]$fm['hemo_raw_bytes'] -gt 0) { ([double]$fm['xlsx_unzipped_xml_bytes']) / ([double]$fm['hemo_raw_bytes']) } else { 0 }
        $diffHemo = ([string]$df['hemo']['changed_lines'] + ' line changed (+' + $df['hemo']['added_lines'] + '/-' + $df['hemo']['removed_lines'] + ')')
        $xmlDiffCounts = ([string]$df['xlsx']['xml_changed_lines'] + ' lines changed (+' + $df['xlsx']['xml_added_lines'] + '/-' + $df['xlsx']['xml_removed_lines'] + ') across ' + $df['xlsx']['changed_zip_entries'] + ' entries')
        if ($df['xlsx']['git_treats_as_binary']) {
            $diffXlsx = 'binary (git); ' + $xmlDiffCounts
        }
        else {
            $diffXlsx = $xmlDiffCounts
        }
        Add-Md ('| ' + $wb['name'] + ' | ' + (Format-Inv $hemoKb '0.0') + ' | ' + (Format-Inv $hemoGzKb '0.0') + ' | ' + (Format-Inv $xlsxKb '0.0') + ' | ' + (Format-Inv $xmlKb '0.0') + ' | ' + (Format-Inv $ratio '0.00') + 'x | ' + $tk['hemo_raw']['estimated_tokens'] + ' (' + $tk['hemo_raw']['bytes'] + ' B) | ' + $tk['xlsx_unzipped_xml']['estimated_tokens'] + ' (' + $tk['xlsx_unzipped_xml']['bytes'] + ' B) | ' + $tk['hemo_read_compact_slice']['estimated_tokens'] + ' (' + $tk['hemo_read_compact_slice']['bytes'] + ' B) | .grid ' + $diffHemo + '; .xlsx ' + $diffXlsx + ' |')
    }
    Add-Md ''
    Add-Md 'Token estimates use `round(chars / 4)` with exact byte counts in parentheses. `.grid` sizes/tokens are measured after canonical `hemo format` coalescing on a temp copy. The 50-row `hemo read --compact` slice uses the workbook''s first sheet and its used column range (`A1:C50` for W1, `A1:D50` for W2/W3, `A1:B50` for W4).'
    Add-Md ''

    Add-Md '## Table 4: Pillar 2 Reliability Matrix'
    Add-Md ''
    Add-Md '| # | Reliability check | Expected | Observed | Result |'
    Add-Md '|---:|---|---|---|---|'
    $ci = 0
    foreach ($chk in $reliabilityChecks) {
        $ci++
        $det = $chk['details']
        $observed = ''
        if ($chk['id'] -eq 'revision_conflict') {
            $observed = 'exit ' + [string]$det['exit_code'] + ', codes=[' + (@($det['diagnostic_codes']) -join ', ') + '], file_unchanged=' + [string]$det['file_unchanged'] + ', valid_after=' + [string]$det['valid_after'] + ' (attempts=' + [string]$det['attempts'] + ')'
        }
        elseif ($chk['id'] -eq 'malformed_formula') {
            $observed = 'exit ' + [string]$det['exit_code'] + ', codes=[' + (@($det['diagnostic_codes']) -join ', ') + '], file_unchanged=' + [string]$det['file_unchanged'] + ', valid_after=' + [string]$det['valid_after']
        }
        elseif ($chk['id'] -eq 'deep_cycle') {
            $observed = 'check exit ' + [string]$det['cycle_check_exit_code'] + ', E_CIRCULAR_REF count=' + [string]$det['circular_diagnostic_occurrences'] + ', crashed=' + [string]$det['crashed'] + ', recovery mutate exit ' + [string]$det['recovery_mutate_exit_code'] + ', re-check exit ' + [string]$det['recovery_check_exit_code']
        }
        elseif ($chk['id'] -eq 'zero_stale_cache') {
            $observed = 'before=' + [string]$det['before_value'] + ', expected=' + [string]$det['expected_value'] + ', observed=' + [string]$det['observed_value'] + ', stale_reads=' + [string]$det['stale_reads']
        }
        if ($det.Contains('error')) { $observed += '; error=' + [string]$det['error'] }
        Add-Md ('| ' + $ci + ' | ' + $chk['name'] + ' | ' + $chk['expected'] + ' | ' + (Md-Escape $observed) + ' | ' + $(if ($chk['passed']) { 'PASS' } else { 'FAIL' }) + ' |')
    }
    Add-Md ''
    Add-Md ('**Reliability result: ' + $passedCount + '/' + $totalCount + ' passed.**')
    Add-Md ''

    Add-Md '## Process Hygiene & Notes'
    Add-Md ''
    $trackedLogicalNames = @($trackedNames | ForEach-Object { Get-TrackedLogicalName $_ })
    Add-Md ('- Orphan process check (`' + ($trackedLogicalNames -join '`, `') + '`): pre-existing tracked PIDs remain untouched; lingering COM hosts cleaned during COM cleanup: ' + $orphanCleanupCount + '; killed at final check: ' + $orphanKilledNow + '; **remaining: ' + $orphanRemaining + '**.')
    Add-Md '- `openpyxl` cannot recalculate formulas. Its cold-load and mutate+save rows are reported honestly with `recalculates_formulas: false`; formula values remain strings / uncached unless a separate calculation engine is invoked.'
    Add-Md '- Desktop COM cold operations open the workbook read-only and call `CalculateFull`; edit operations use a fresh temp copy, set `A1 = 999`, call `CalculateFull`, and save. Wall time is measured inside the isolated driver from COM activation through workbook close; CPU combines driver + COM host CPU; Peak RAM is the larger of the two processes'' peak working sets.'
    Add-Md '- Every COM run snapshots pre-existing COM host processes and quits/releases the COM object; any surviving process started by the benchmark is terminated and counted.'
    Add-Md ('- LibreOffice Calc baseline: `' + $libreoffice['status'] + '` (' + $libreoffice['note'] + ').')
    if ($comStatus -ne 'available') {
        Add-Md ('- Desktop COM baseline skipped: `' + $comStatus + '`' + $(if ($comSkipReason) { ' — ' + $comSkipReason } else { '' }) + '.')
    }
    Add-Md '- 1-cell `.grid` diff changes one formula line (e.g., `Assumptions!B123`, `Drivers!B2`, `Data!D2` or `Sheet1!A2`) in the canonical text. The matching `.xlsx` edit is performed via openpyxl load/save, which regenerates the archive; git treats the compressed file as binary, while the decompressed XML diff reflects the touched worksheet plus document metadata.'
    Add-Md ''
    Add-Md '## Raw JSON'
    Add-Md ''
    Add-Md ('Full structured results: `' + (Split-Path -Leaf $outJsonFull) + '` (schema_version 1).')
    Add-Md ''

    $mdText = ($md -join "`n")
    $tmpMd = $outMdFull + '.tmp'
    [System.IO.File]::WriteAllText($tmpMd, $mdText, $utf8NoBom)
    Move-Item -LiteralPath $tmpMd -Destination $outMdFull -Force

    # Console summary
    Write-Host ''
    Write-Host ('Reliability checks: ' + $passedCount + '/' + $totalCount + ' passed')
    foreach ($wb in $workbookResults) {
        $h1 = $wb['ops']['hemogrid_cold_check']
        $h2 = $wb['ops']['hemogrid_mutate_save']
        $p1 = $wb['ops']['openpyxl_cold_read']
        $p2 = $wb['ops']['openpyxl_mutate_save']
        $c1 = $wb['ops']['xlsx_com_cold_calc']
        $c2 = $wb['ops']['xlsx_com_mutate_save']
        Write-Host ($wb['name'] + ': hemo check=' + (Format-Inv $h1['wall_ms_median'] '0.0') + 'ms/' + (Format-Inv $h1['peak_ram_mb_median'] '0.0') + 'MB, hemo mutate=' + (Format-Inv $h2['wall_ms_median'] '0.0') + 'ms, openpyxl load=' + (Format-Inv $p1['wall_ms_median'] '0.0') + 'ms, openpyxl save=' + (Format-Inv $p2['wall_ms_median'] '0.0') + 'ms, com cold=' + (Format-Inv $c1['wall_ms_median'] '0.0') + 'ms [' + $c1['status'] + '], com save=' + (Format-Inv $c2['wall_ms_median'] '0.0') + 'ms [' + $c2['status'] + ']')
    }
    Write-Host ('Orphans remaining: ' + $orphanRemaining + ' (cleaned ' + $totalOrphansCleaned + ')')
    Write-Host ('JSON written to ' + $outJsonFull)
    Write-Host ('Markdown written to ' + $outMdFull)

    if (-not $mainRunOk) { $exitCode = 1 }
    if (-not ($totalCount -gt 0 -and $passedCount -eq $totalCount)) { $exitCode = 1 }
    if ($orphanRemaining -gt 0) { $exitCode = 1 }
}
catch {
    $errorMessage = [string]$_.Exception.Message
    Write-Host ('ERROR: ' + $errorMessage)
    try { Write-Host ([string]$_.ScriptStackTrace) } catch { }
    $exitCode = 1
}
finally {
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
    # Last-chance cleanup of any tracked process started while this script ran.
    foreach ($pname in $trackedNames) {
        $preIds = @($preTrackedIds[$pname])
        $left = @(Get-NewProcessIds -name $pname -preIds ([int[]]$preIds))
        foreach ($lid in $left) {
            try { Stop-Process -Id $lid -Force -ErrorAction SilentlyContinue } catch { }
        }
    }
}
exit $exitCode
