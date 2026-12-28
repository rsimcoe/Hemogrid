# Keyboard-only visual screenshot capture for examples/acme_3statement_model.grid.
# Windows PowerShell 5.1 compatible. Reuses tests/winapp/HemogridWinApp.psm1.
# Launches the native UI on Assumptions (sheet 0), cycles all 5 sheets with gt,
# saves one PNG per sheet under tests/winapp/artifacts/demo-<timestamp>/.

$ErrorActionPreference = 'Stop'

$script:RepoRoot = Split-Path -Parent $PSScriptRoot
$modulePath = Join-Path $script:RepoRoot 'tests\winapp\HemogridWinApp.psm1'
$workbook = Join-Path $script:RepoRoot 'examples\acme_3statement_model.grid'
$artifactBase = Join-Path $script:RepoRoot 'tests\winapp\artifacts'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$artifactDir = Join-Path $artifactBase ('demo-' + $stamp)

Import-Module $modulePath -Force

function Get-TreeFingerprint {
    param([Parameter(Mandatory = $true)][string]$Tree)
    $lines = @()
    foreach ($line in ($Tree -split "`r?`n")) {
        $trimmed = $line.Trim()
        if ($trimmed.Length -eq 0) { continue }
        $lines += ($trimmed -replace '-[0-9a-fA-F]{4}(?=\s|$)', '')
    }
    $sorted = @($lines | Sort-Object)
    $payload = ($sorted -join "`n")
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($payload)
        $hash = $sha.ComputeHash($bytes)
        return ([System.BitConverter]::ToString($hash) -replace '-', '').Substring(0, 12)
    } finally {
        $sha.Dispose()
    }
}

$sheetFiles = @(
    '01-assumptions',
    '02-income-statement',
    '03-balance-sheet',
    '04-cash-flow',
    '05-dcf'
)

$session = $null
$captured = New-Object System.Collections.ArrayList
$fingerprints = New-Object System.Collections.ArrayList
$endFingerprint = ''
$failed = $false

$existingPids = @()
foreach ($proc in @(Get-Process -Name 'hemo' -ErrorAction SilentlyContinue)) {
    $existingPids += $proc.Id
}

try {
    $ready = Assert-WinAppReady
    Write-Output ('winapp ' + $ready.Version + ' | ' + $ready.HemoExe)

    if (-not (Test-Path -LiteralPath $artifactDir)) {
        New-Item -ItemType Directory -Force -Path $artifactDir | Out-Null
    }
    $env:HEMO_WINAPP_RUN_DIR = $artifactDir

    $session = Start-HemoSession -FilePath $workbook
    Start-Sleep -Milliseconds 600

    for ($i = 0; $i -lt $sheetFiles.Count; $i++) {
        if ($i -gt 0) {
            Send-HemoKeys -Session $session -Keys 'g' -DelayMs 180
            Send-HemoKeys -Session $session -Keys 't' -DelayMs 420
        }
        $tree = Get-HemoUiTree -Session $session
        if ($tree -notmatch 'DataGrid') {
            throw ('Window tree is missing the grid surface before capture ' + $sheetFiles[$i] + '.')
        }
        [void]$fingerprints.Add((Get-TreeFingerprint -Tree $tree))
        $path = Save-HemoScreenshot -Session $session -Name $sheetFiles[$i]
        $expectedName = $sheetFiles[$i] + '.png'
        if ([System.IO.Path]::GetFileName($path) -ne $expectedName) {
            throw ('Unexpected screenshot name: ' + $path)
        }
        if (-not (Test-Path -LiteralPath $path)) {
            throw ('Screenshot was not written: ' + $path)
        }
        $size = (Get-Item -LiteralPath $path).Length
        if ($size -le 0) {
            throw ('Screenshot is empty: ' + $path)
        }
        [void]$captured.Add([pscustomobject]@{
            Name = $expectedName
            Path = $path
            Bytes = $size
            Fingerprint = $fingerprints[$i]
        })
    }

    # Cycle once more with gt: must wrap round to the starting sheet (Assumptions).
    Send-HemoKeys -Session $session -Keys 'g' -DelayMs 180
    Send-HemoKeys -Session $session -Keys 't' -DelayMs 420
    $endTree = Get-HemoUiTree -Session $session
    if ($endTree -notmatch 'DataGrid') {
        throw 'Window tree is missing the grid surface after cycling back.'
    }
    $endFingerprint = Get-TreeFingerprint -Tree $endTree
} catch {
    $failed = $true
    Write-Output ('ERROR: ' + $_.Exception.Message)
} finally {
    if ($null -ne $session) {
        try { Stop-HemoSession -Session $session } catch { }
    }
    $deadline = [DateTime]::UtcNow.AddMilliseconds(2500)
    if ($null -ne $session -and $session.Pid) {
        while ([DateTime]::UtcNow -lt $deadline) {
            $alive = @(Get-Process -Id $session.Pid -ErrorAction SilentlyContinue)
            if ($alive.Count -eq 0) { break }
            Start-Sleep -Milliseconds 100
        }
    }
}

# Orphan check: any newly left-over hemo.exe process fails the capture run.
$orphans = @()
foreach ($proc in @(Get-Process -Name 'hemo' -ErrorAction SilentlyContinue)) {
    if ($existingPids -notcontains $proc.Id) {
        $orphans += $proc
    }
}
if ($orphans.Count -gt 0) {
    $failed = $true
    Write-Output ('ERROR: ' + $orphans.Count + ' orphan hemo.exe process(es) remain.')
    foreach ($proc in $orphans) {
        try { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue } catch { }
    }
}

Write-Output ('Artifact directory: ' + $artifactDir)
foreach ($shot in $captured) {
    Write-Output ('  ' + $shot.Name + '  ' + $shot.Bytes + ' bytes  tree=' + $shot.Fingerprint)
}

# Verify cycling: 5 distinct sheet layouts, and gt #5 wraps back to the start layout.
$distinct = @($fingerprints | Select-Object -Unique)
if ($captured.Count -ne 5 -or $distinct.Count -ne 5) {
    $failed = $true
    Write-Output ('ERROR: expected 5 distinct sheet states, observed ' + $distinct.Count + ' (' + ($fingerprints -join ',') + ').')
}
if ($fingerprints.Count -gt 0 -and $endFingerprint -ne $fingerprints[0]) {
    $failed = $true
    Write-Output ('ERROR: gt did not wrap back to the starting sheet (start=' + $fingerprints[0] + ', end=' + $endFingerprint + ').')
}

if ($failed) {
    Write-Output 'RESULT: FAIL'
    exit 1
}
Write-Output ('RESULT: PASS - 5 screenshots captured, cycle wrapped to start (tree=' + $endFingerprint + '), 0 orphan hemo.exe processes.')
exit 0
