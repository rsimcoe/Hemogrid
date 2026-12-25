param(
    [string]$Filter = '',
    [switch]$CaptureScreenshots,
    [switch]$Build
)

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Split-Path -Parent (Split-Path -Parent $scriptDir)
Set-Location $repoRoot

$modulePath = Join-Path $scriptDir 'HemogridWinApp.psm1'
Import-Module $modulePath -Force

try {
    $ready = Assert-WinAppReady -Build:$Build
} catch {
    Write-Host ("SETUP FAILED: " + $_.Exception.Message) -ForegroundColor Red
    exit 1
}
Write-Host ("winapp " + $ready.Version + " | " + $ready.HemoExe)

$runId = Get-Date -Format 'yyyyMMdd-HHmmss'
$artifactRunDir = Join-Path (Join-Path $scriptDir 'artifacts') $runId
New-Item -ItemType Directory -Force -Path $artifactRunDir | Out-Null
$env:HEMO_WINAPP_RUN_DIR = $artifactRunDir
if ($CaptureScreenshots) {
    $env:HEMO_WINAPP_CAPTURE = '1'
} else {
    $env:HEMO_WINAPP_CAPTURE = '0'
}

$allTests = @(Get-ChildItem -Path $scriptDir -File | Where-Object { $_.Name -match '^[0-9][0-9]_.*\.ps1$' } | Sort-Object Name)
if ($Filter) {
    $allTests = @($allTests | Where-Object {
        $_.Name -like ("*" + $Filter + "*") -or
        $_.BaseName -like ("*" + $Filter + "*") -or
        $_.Name -like $Filter
    })
}
if ($allTests.Count -eq 0) {
    Write-Host ("No tests matched filter '" + $Filter + "' in " + $scriptDir) -ForegroundColor Red
    exit 1
}

$psExe = Join-Path $PSHOME 'powershell.exe'
if (-not (Test-Path -LiteralPath $psExe)) {
    $psExe = 'powershell.exe'
}

$beforePids = @{}
foreach ($procName in @('hemo', 'Hemogrid')) {
    $ids = @()
    foreach ($proc in @(Get-Process -Name $procName -ErrorAction SilentlyContinue)) {
        $ids += $proc.Id
    }
    $beforePids[$procName] = $ids
}

$passed = 0
$failed = 0
$clock = New-Object System.Diagnostics.Stopwatch
$clock.Start()

foreach ($test in $allTests) {
    Write-Host ("RUN  " + $test.Name)
    $testClock = New-Object System.Diagnostics.Stopwatch
    $testClock.Start()
    $output = & $psExe -NoProfile -ExecutionPolicy Bypass -File $test.FullName 2>&1
    $code = $LASTEXITCODE
    $testClock.Stop()
    foreach ($line in @($output)) {
        if ($null -ne $line) {
            Write-Host ("     " + [string]$line)
        }
    }
    $seconds = [Math]::Round($testClock.Elapsed.TotalSeconds, 2)
    if ($code -eq 0) {
        $passed += 1
        Write-Host ("PASS " + $test.Name + " (" + $seconds + "s)") -ForegroundColor Green
    } else {
        $failed += 1
        Write-Host ("FAIL " + $test.Name + " exit=" + $code + " (" + $seconds + "s)") -ForegroundColor Red
        $live = @(Get-Process -Name hemo -ErrorAction SilentlyContinue)
        if ($live.Count -gt 0) {
            try {
                $winappCmd = $ready.WinApp
                if ($winappCmd) {
                    $shot = Join-Path $artifactRunDir ($test.BaseName + '-failure.png')
                    & $winappCmd ui screenshot -a Hemogrid -o $shot 2>&1 | Out-Null
                    if (Test-Path -LiteralPath $shot) {
                        Write-Host ("     Saved failure screenshot: " + $shot) -ForegroundColor Yellow
                    }
                }
            } catch {
                # Best-effort failure screenshot.
            }
        }
    }
}

$clock.Stop()
$totalSeconds = [Math]::Round($clock.Elapsed.TotalSeconds, 2)
Write-Host ("Summary: " + $passed + " passed, " + $failed + " failed, " + $allTests.Count + " total (" + $totalSeconds + "s)")

$orphanFailure = $false
foreach ($procName in @('hemo', 'Hemogrid')) {
    $orphans = @()
    foreach ($proc in @(Get-Process -Name $procName -ErrorAction SilentlyContinue)) {
        if ($beforePids[$procName] -notcontains $proc.Id) {
            $orphans += $proc
        }
    }
    if ($orphans.Count -gt 0) {
        $orphanFailure = $true
        Write-Host ("ERROR: " + $orphans.Count + " orphan " + $procName + ".exe process(es) left behind.") -ForegroundColor Red
        foreach ($proc in $orphans) {
            try {
                Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
            } catch {
                # Best-effort cleanup.
            }
        }
    }
}

if ($failed -gt 0 -or $orphanFailure) {
    exit 1
}
exit 0
