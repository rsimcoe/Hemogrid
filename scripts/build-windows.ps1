param(
    [switch]$SkipHemoBuild,
    [switch]$Release,
    [switch]$ForceIcon
)

# One-command Windows build for Hemogrid (Windows PowerShell 5.1):
#   1. Builds hemo.exe from Blood (unless -SkipHemoBuild):
#      - default: dev build (`build cli.main -o hemo.exe`)
#      - -Release: optimized build (`build cli.main -o hemo.exe --release --opt 3 --lto thin`)
#   2. Generates assets/hemogrid.png and assets/hemogrid.ico from the source icon.
#   3. Compiles the native GUI launcher Hemogrid.exe with the embedded icon.

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$hemoExe = Join-Path $repoRoot 'hemo.exe'
$iconScript = Join-Path $PSScriptRoot 'build-icon.ps1'
$iconSource = Join-Path $repoRoot 'assets\hemogrid_source.jpg'
$iconPng = Join-Path $repoRoot 'assets\hemogrid.png'
$iconIco = Join-Path $repoRoot 'assets\hemogrid.ico'
$launcherSource = Join-Path $repoRoot 'launcher\HemogridLauncher.cs'
$launcherExe = Join-Path $repoRoot 'Hemogrid.exe'

function Fail([string]$message) {
    Write-Error $message
    exit 1
}

function Find-Blood {
    if (-not [string]::IsNullOrEmpty($env:BLOOD_EXE)) {
        if (Test-Path -LiteralPath $env:BLOOD_EXE -PathType Leaf) { return $env:BLOOD_EXE }
        Fail "BLOOD_EXE is set but not found: $($env:BLOOD_EXE)"
    }
    $cmd = Get-Command blood.exe -ErrorAction SilentlyContinue
    if ($null -ne $cmd -and (Test-Path -LiteralPath $cmd.Source -PathType Leaf)) { return $cmd.Source }
    $candidates = @(
        (Join-Path $repoRoot 'blood.exe'),
        (Join-Path $env:USERPROFILE 'blood-win\blood.exe')
    )
    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c -PathType Leaf) { return $c }
    }
    Fail "blood.exe not found. Add it to PATH, place it in the repo root or %USERPROFILE%\blood-win, or set BLOOD_EXE."
}

function Find-Csc {
    $framework64 = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    if (Test-Path -LiteralPath $framework64 -PathType Leaf) { return $framework64 }
    $framework32 = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
    if (Test-Path -LiteralPath $framework32 -PathType Leaf) { return $framework32 }
    Fail "C# compiler csc.exe (Framework 4.x) was not found under $env:WINDIR\Microsoft.NET."
}

try {
    Push-Location $repoRoot
    try {
        if (-not $SkipHemoBuild) {
            $blood = Find-Blood
            if ($Release) {
                $buildMode = 'release (opt=3, lto=thin)'
                Write-Host "Building hemo.exe in $buildMode mode with $blood ..."
                & $blood build cli.main -o hemo.exe --release --opt 3 --lto thin
            }
            else {
                $buildMode = 'dev'
                Write-Host "Building hemo.exe in $buildMode mode with $blood ..."
                & $blood build cli.main -o hemo.exe
            }
            if ($LASTEXITCODE -ne 0) { Fail "blood build failed with exit code $LASTEXITCODE" }
            if (-not (Test-Path -LiteralPath $hemoExe -PathType Leaf)) { Fail "Expected output not found: $hemoExe" }
            Write-Host "hemo.exe built in $buildMode mode."
            try {
                Set-Content -LiteralPath ($hemoExe + '.buildmode') -Value $buildMode -Encoding Ascii
            }
            catch {
                Write-Warning ("Could not write build-mode marker: " + $_.Exception.Message)
            }
        }
        else {
            Write-Host "Skipping hemo.exe build (-SkipHemoBuild)."
        }

        $needIcon = $ForceIcon -or (-not (Test-Path -LiteralPath $iconIco -PathType Leaf)) -or (-not (Test-Path -LiteralPath $iconPng -PathType Leaf))
        if (-not $needIcon) {
            $sourceTime = (Get-Item -LiteralPath $iconSource).LastWriteTimeUtc
            $icoTime = (Get-Item -LiteralPath $iconIco).LastWriteTimeUtc
            $pngTime = (Get-Item -LiteralPath $iconPng).LastWriteTimeUtc
            if ($icoTime -lt $sourceTime -or $pngTime -lt $sourceTime) { $needIcon = $true }
        }

        if ($needIcon) {
            Write-Host "Building icon assets..."
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $iconScript
            if ($LASTEXITCODE -ne 0) { Fail "Icon build failed with exit code $LASTEXITCODE" }
            if (-not (Test-Path -LiteralPath $iconPng -PathType Leaf)) { Fail "Expected icon PNG not found: $iconPng" }
            if (-not (Test-Path -LiteralPath $iconIco -PathType Leaf)) { Fail "Expected icon ICO not found: $iconIco" }
        }
        else {
            Write-Host "Icon assets are up to date."
        }

        if (-not (Test-Path -LiteralPath $launcherSource -PathType Leaf)) { Fail "Launcher source not found: $launcherSource" }
        $csc = Find-Csc
        Write-Host "Compiling Hemogrid.exe with $csc ..."
        & $csc /nologo /target:winexe /win32icon:assets\hemogrid.ico /optimize+ /out:Hemogrid.exe launcher\HemogridLauncher.cs
        if ($LASTEXITCODE -ne 0) { Fail "Launcher compilation failed with exit code $LASTEXITCODE" }
        if (-not (Test-Path -LiteralPath $launcherExe -PathType Leaf)) { Fail "Expected launcher not found: $launcherExe" }

        Write-Host "Windows build succeeded:"
        Write-Host "  $hemoExe"
        Write-Host "  $launcherExe"
        Write-Host "  $iconPng"
        Write-Host "  $iconIco"
        exit 0
    }
    finally {
        Pop-Location
    }
}
catch {
    Write-Error ("Windows build failed: " + $_.Exception.Message)
    exit 1
}
