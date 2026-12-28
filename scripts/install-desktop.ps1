param(
    [switch]$NoDesktop,
    [switch]$NoFileAssoc,
    [switch]$Uninstall
)

# Per-user Windows desktop integration for Hemogrid (Windows PowerShell 5.1).
# Touches only user folders (%APPDATA%, %USERPROFILE%\Desktop) and HKCU; no admin/UAC required.
#   - Creates Start Menu and Desktop shortcuts for Hemogrid.exe.
#   - Registers .grid as a per-user file association for Hemogrid.exe.
#   - -Uninstall removes the shortcuts and HKCU file-association keys.

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$hemogridExe = Join-Path $repoRoot 'Hemogrid.exe'
$hemoExe = Join-Path $repoRoot 'hemo.exe'
$startMenuDir = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
$startMenuLnk = Join-Path $startMenuDir 'Hemogrid.lnk'
$desktopDir = [Environment]::GetFolderPath('Desktop')
if ([string]::IsNullOrWhiteSpace($desktopDir)) {
    $desktopDir = Join-Path $env:USERPROFILE 'Desktop'
}
$desktopLnk = Join-Path $desktopDir 'Hemogrid.lnk'
$description = 'Hemogrid Keyboard-First Spreadsheet'
$iconLocation = ($hemogridExe + ',0')
$regGridKey = 'HKCU:\Software\Classes\.grid'
$regLegacyHemoKey = 'HKCU:\Software\Classes\.hemo'
$regProgIdKey = 'HKCU:\Software\Classes\Hemogrid.Workbook'

function Invoke-ShellRefresh {
    if (-not ('HemogridShellNotify' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class HemogridShellNotify
{
    [DllImport("shell32.dll")]
    public static extern void SHChangeNotify(uint wEventId, uint uFlags, IntPtr dwItem1, IntPtr dwItem2);
}
'@
    }
    # SHCNE_ASSOCCHANGED = 0x08000000, SHCNF_IDLIST = 0x0000
    [HemogridShellNotify]::SHChangeNotify(0x08000000, 0x0000, [IntPtr]::Zero, [IntPtr]::Zero)
}

function New-HemogridShortcut {
    param(
        [Parameter(Mandatory = $true)][string]$LnkPath,
        [Parameter(Mandatory = $true)][string]$TargetPath,
        [Parameter(Mandatory = $true)][string]$WorkingDirectory,
        [Parameter(Mandatory = $true)][string]$IconLocation,
        [Parameter(Mandatory = $true)][string]$Description
    )

    $parent = Split-Path -Parent $LnkPath
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Force -Path $parent | Out-Null
    }
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($LnkPath)
    $shortcut.TargetPath = $TargetPath
    $shortcut.WorkingDirectory = $WorkingDirectory
    $shortcut.IconLocation = $IconLocation
    $shortcut.Description = $Description
    $shortcut.Save()
}

function Remove-ShortcutIfExists {
    param([Parameter(Mandatory = $true)][string]$LnkPath)
    if (Test-Path -LiteralPath $LnkPath) {
        Remove-Item -LiteralPath $LnkPath -Force
        return $true
    }
    return $false
}

if ($Uninstall) {
    $removedStart = Remove-ShortcutIfExists -LnkPath $startMenuLnk
    $removedDesktop = Remove-ShortcutIfExists -LnkPath $desktopLnk
    $removedKeys = @()
    foreach ($key in @($regGridKey, $regProgIdKey)) {
        if (Test-Path -Path $key) {
            Remove-Item -Path $key -Recurse -Force
            $removedKeys += $key
        }
    }
    if (Test-Path -Path $regLegacyHemoKey) {
        $legacyVal = (Get-ItemProperty -Path $regLegacyHemoKey -Name '(default)' -ErrorAction SilentlyContinue).'(default)'
        if ($legacyVal -eq 'Hemogrid.Workbook') {
            Remove-Item -Path $regLegacyHemoKey -Recurse -Force
            $removedKeys += $regLegacyHemoKey
        }
    }
    Invoke-ShellRefresh

    Write-Host 'Hemogrid desktop uninstall complete:'
    if ($removedStart) {
        Write-Host ('  Removed Start Menu shortcut: ' + $startMenuLnk)
    } else {
        Write-Host ('  Start Menu shortcut not present: ' + $startMenuLnk)
    }
    if ($removedDesktop) {
        Write-Host ('  Removed Desktop shortcut: ' + $desktopLnk)
    } else {
        Write-Host ('  Desktop shortcut not present: ' + $desktopLnk)
    }
    if ($removedKeys.Count -gt 0) {
        Write-Host ('  Removed registry keys: ' + ($removedKeys -join ', '))
    } else {
        Write-Host '  File association registry keys not present.'
    }
    exit 0
}

$missing = @()
if (-not (Test-Path -LiteralPath $hemogridExe -PathType Leaf)) { $missing += 'Hemogrid.exe' }
if (-not (Test-Path -LiteralPath $hemoExe -PathType Leaf)) { $missing += 'hemo.exe' }
if ($missing.Count -gt 0) {
    [Console]::Error.WriteLine("ERROR: Missing " + ($missing -join ', ') + " in $repoRoot. Run 'powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1' first.")
    exit 1
}

New-HemogridShortcut -LnkPath $startMenuLnk -TargetPath $hemogridExe -WorkingDirectory $repoRoot -IconLocation $iconLocation -Description $description

$desktopInstalled = $false
if (-not $NoDesktop) {
    New-HemogridShortcut -LnkPath $desktopLnk -TargetPath $hemogridExe -WorkingDirectory $repoRoot -IconLocation $iconLocation -Description $description
    $desktopInstalled = $true
}

$assocInstalled = $false
if (-not $NoFileAssoc) {
    New-Item -Path $regGridKey -Force | Out-Null
    Set-Item -Path $regGridKey -Value 'Hemogrid.Workbook'

    New-Item -Path $regProgIdKey -Force | Out-Null
    Set-Item -Path $regProgIdKey -Value 'Hemogrid Workbook'

    $iconKey = $regProgIdKey + '\DefaultIcon'
    New-Item -Path $iconKey -Force | Out-Null
    Set-Item -Path $iconKey -Value $iconLocation

    $commandKey = $regProgIdKey + '\shell\open\command'
    New-Item -Path $commandKey -Force | Out-Null
    Set-Item -Path $commandKey -Value ('"' + $hemogridExe + '" "%1"')

    $assocInstalled = $true
}

Invoke-ShellRefresh

Write-Host 'Hemogrid desktop install complete:'
Write-Host ('  Start Menu shortcut: ' + $startMenuLnk + ' -> ' + $hemogridExe)
if ($desktopInstalled) {
    Write-Host ('  Desktop shortcut: ' + $desktopLnk + ' -> ' + $hemogridExe)
} else {
    Write-Host '  Desktop shortcut: skipped (-NoDesktop)'
}
if ($assocInstalled) {
    Write-Host ('  File association: .grid -> Hemogrid.Workbook -> "' + $hemogridExe + '" "%1"')
} else {
    Write-Host '  File association: skipped (-NoFileAssoc)'
}
exit 0
