param(
    [switch]$SkipBuild,
    [string]$OutPath = ''
)

# Builds a release Windows package (Hemogrid-win64.zip) ready to share with coworkers.
# Coworkers simply extract the zip to any folder and double-click Hemogrid.exe.

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$buildScript = Join-Path $PSScriptRoot 'build-windows.ps1'

if ([string]::IsNullOrWhiteSpace($OutPath)) {
    $OutPath = Join-Path $repoRoot 'dist\Hemogrid-win64.zip'
}

if (-not $SkipBuild) {
    Write-Host 'Building release binaries (hemo.exe + Hemogrid.exe)...'
    & $buildScript -Release
    if ($LASTEXITCODE -ne 0) {
        Write-Error "build-windows.ps1 -Release failed with exit code $LASTEXITCODE"
        exit $LASTEXITCODE
    }
}

$requiredFiles = @(
    @{ Src = 'Hemogrid.exe'; Dst = 'Hemogrid.exe' },
    @{ Src = 'hemo.exe'; Dst = 'hemo.exe' },
    @{ Src = 'shortcuts.html'; Dst = 'shortcuts.html' },
    @{ Src = 'functions.html'; Dst = 'functions.html' },
    @{ Src = 'examples\acme_3statement_model.grid'; Dst = 'examples\acme_3statement_model.grid' },
    @{ Src = 'scripts\install-desktop.ps1'; Dst = 'scripts\install-desktop.ps1' }
)

foreach ($item in $requiredFiles) {
    $fullSrc = Join-Path $repoRoot $item.Src
    if (-not (Test-Path -LiteralPath $fullSrc -PathType Leaf)) {
        Write-Error "Required file not found: $fullSrc"
        exit 1
    }
}

$stageDir = Join-Path ([System.IO.Path]::GetTempPath()) ('hemogrid-pkg-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $stageDir | Out-Null

try {
    foreach ($item in $requiredFiles) {
        $fullSrc = Join-Path $repoRoot $item.Src
        $fullDst = Join-Path $stageDir $item.Dst
        $dstParent = Split-Path -Parent $fullDst
        if (-not (Test-Path -LiteralPath $dstParent)) {
            New-Item -ItemType Directory -Force -Path $dstParent | Out-Null
        }
        Copy-Item -LiteralPath $fullSrc -Destination $fullDst -Force
    }

    $readmeText = @"
Hemogrid (Windows x64)
======================

Quick Start
-----------
1. Extract this entire zip to a folder on your PC (for example: C:\Users\<you>\Hemogrid).
   Keep Hemogrid.exe and hemo.exe in the same folder.
2. Double-click Hemogrid.exe to open Hemogrid.
   (If Windows SmartScreen shows "Windows protected your PC", click "More info" -> "Run anyway".)
3. Press ? inside Hemogrid for keyboard shortcuts, or open shortcuts.html and functions.html
   in your browser.

Try the Sample Workbook
-----------------------
From inside Hemogrid, press : then type:
  e examples\acme_3statement_model.grid
and press Enter (or drag a .grid file onto Hemogrid.exe).

Optional: Shortcuts & .grid Double-Click Association
----------------------------------------------------
To add Start Menu / Desktop shortcuts and open .grid files by double-clicking
(per-user only, no administrator rights needed), open PowerShell in this folder and run:

  powershell -ExecutionPolicy Bypass -File scripts\install-desktop.ps1

To remove those shortcuts and the .grid file association later, run:

  powershell -ExecutionPolicy Bypass -File scripts\install-desktop.ps1 -Uninstall
"@

    $utf8NoBom = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText((Join-Path $stageDir 'README.txt'), $readmeText, $utf8NoBom)

    $outParent = Split-Path -Parent $OutPath
    if (-not [string]::IsNullOrWhiteSpace($outParent) -and -not (Test-Path -LiteralPath $outParent)) {
        New-Item -ItemType Directory -Force -Path $outParent | Out-Null
    }
    if (Test-Path -LiteralPath $OutPath) {
        Remove-Item -LiteralPath $OutPath -Force
    }

    Compress-Archive -Path (Join-Path $stageDir '*') -DestinationPath $OutPath -CompressionLevel Optimal

    $zipInfo = Get-Item -LiteralPath $OutPath
    $sizeMb = [Math]::Round($zipInfo.Length / 1MB, 2)
    Write-Host ''
    Write-Host ('Package created: ' + $zipInfo.FullName + " ($sizeMb MB)")
    Write-Host 'Contents:'
    foreach ($item in $requiredFiles) {
        Write-Host ('  ' + $item.Dst)
    }
    Write-Host '  README.txt'
}
finally {
    if (Test-Path -LiteralPath $stageDir) {
        Remove-Item -LiteralPath $stageDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
