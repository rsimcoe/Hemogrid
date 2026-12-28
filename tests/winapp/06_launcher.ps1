$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'HemogridWinApp.psm1') -Force

$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$hemogridExe = Join-Path $repoRoot 'Hemogrid.exe'

if (-not ('HemogridLauncherWin32' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class HemogridLauncherWin32
{
    private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll")]
    private static extern bool EnumWindows(EnumWindowsProc enumProc, IntPtr lParam);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetClassName(IntPtr hWnd, StringBuilder className, int maxCount);

    [DllImport("user32.dll")]
    private static extern bool IsWindowVisible(IntPtr hWnd);

    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    private static extern IntPtr SendMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);

    public static bool WindowHasIcon(long hwnd)
    {
        IntPtr h = new IntPtr(hwnd);
        IntPtr big = SendMessage(h, 0x007F, new IntPtr(1), IntPtr.Zero);   // WM_GETICON, ICON_BIG
        IntPtr small = SendMessage(h, 0x007F, new IntPtr(0), IntPtr.Zero); // WM_GETICON, ICON_SMALL
        return big != IntPtr.Zero && small != IntPtr.Zero;
    }

    public static long[] GetVisibleWindowHandlesByClass(string className)
    {
        List<long> handles = new List<long>();
        EnumWindows(delegate(IntPtr hWnd, IntPtr lParam)
        {
            if (!IsWindowVisible(hWnd)) { return true; }
            StringBuilder sb = new StringBuilder(256);
            int len = GetClassName(hWnd, sb, sb.Capacity);
            if (len > 0 && string.Equals(sb.ToString(), className, StringComparison.Ordinal))
            {
                handles.Add(hWnd.ToInt64());
            }
            return true;
        }, IntPtr.Zero);
        return handles.ToArray();
    }
}
'@
}

function Get-ProcessIdsByName {
    param([Parameter(Mandatory = $true)][string]$Name)
    $ids = @()
    foreach ($proc in @(Get-Process -Name $Name -ErrorAction SilentlyContinue)) {
        $ids += $proc.Id
    }
    return $ids
}

function Get-VisibleConsoleHandles {
    $raw = [HemogridLauncherWin32]::GetVisibleWindowHandlesByClass('ConsoleWindowClass')
    $handles = @()
    foreach ($h in @($raw)) {
        $handles += [int64]$h
    }
    return $handles
}

function Assert-NoNewVisibleConsoleWindow {
    param([long[]]$BeforeHandles = @())
    $after = @(Get-VisibleConsoleHandles)
    $newHandles = @()
    foreach ($h in $after) {
        if ($BeforeHandles -notcontains $h) {
            $newHandles += $h
        }
    }
    Assert-HemoTrue -Condition ($newHandles.Count -eq 0) -Message ("Launcher exposed a visible ConsoleWindowClass window (new handles: " + ($newHandles -join ', ') + ").")
}

function Start-HemogridLauncher {
    param(
        [string]$Argument = '',
        [int]$TimeoutMs = 12000
    )

    if (-not (Test-Path -LiteralPath $hemogridExe -PathType Leaf)) {
        throw "Hemogrid.exe not found at '$hemogridExe'. Run 'powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1' first."
    }

    $beforeHemoPids = @(Get-ProcessIdsByName -Name 'hemo')
    $beforeConsoleHandles = @(Get-VisibleConsoleHandles)

    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $hemogridExe
    $startInfo.Arguments = $Argument
    $startInfo.WorkingDirectory = $repoRoot
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $launcherProcess = [System.Diagnostics.Process]::Start($startInfo)

    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
    $hemoProcess = $null
    $hwnd = [Int64]0
    while ([DateTime]::UtcNow -lt $deadline) {
        foreach ($proc in @(Get-Process -Name 'hemo' -ErrorAction SilentlyContinue)) {
            if ($beforeHemoPids -contains $proc.Id) { continue }
            try {
                $proc.Refresh()
                if ($proc.HasExited) { continue }
                if ($proc.MainWindowHandle -ne [IntPtr]::Zero -and ($proc.MainWindowTitle -eq 'Hemogrid' -or $proc.MainWindowTitle -like 'Hemogrid - *')) {
                    # Retain the process handle while it is alive so ExitCode is readable after exit.
                    [void]$proc.Handle
                    $hemoProcess = $proc
                    $hwnd = $proc.MainWindowHandle.ToInt64()
                    break
                }
            } catch {
                # Process may exit while inspected; keep polling until the deadline.
            }
        }
        if ($null -ne $hemoProcess) { break }
        if ($launcherProcess.HasExited -and $launcherProcess.ExitCode -ne 0) {
            throw ("Hemogrid.exe exited with code " + $launcherProcess.ExitCode + " before a Hemogrid window appeared.")
        }
        Start-Sleep -Milliseconds 100
    }
    if ($null -eq $hemoProcess) {
        try {
            if (-not $launcherProcess.HasExited) { $launcherProcess.Kill() }
        } catch {
            # Best-effort cleanup.
        }
        throw "Timed out after $TimeoutMs ms waiting for a hemo.exe process with window title 'Hemogrid'."
    }

    $session = [pscustomobject]@{
        LauncherProcess = $launcherProcess
        HemoProcess = $hemoProcess
        Process = $hemoProcess
        Pid = $hemoProcess.Id
        Hwnd = $hwnd
        BeforeConsoleHandles = $beforeConsoleHandles
    }

    $ready = $false
    while ([DateTime]::UtcNow -lt $deadline) {
        try {
            $tree = Get-HemoUiTree -Session $session
            if ($tree -match 'Hemogrid') {
                $ready = $true
                break
            }
        } catch {
            # Window may not be inspectable yet; poll until the deadline.
        }
        if ($hemoProcess.HasExited) {
            throw ("hemo.exe exited before the Hemogrid window became ready (exit " + $hemoProcess.ExitCode + ").")
        }
        Start-Sleep -Milliseconds 100
    }
    if (-not $ready) {
        throw "Timed out waiting for winapp to connect to the Hemogrid window (HWND $hwnd)."
    }

    try {
        $shell = New-Object -ComObject WScript.Shell
        [void]$shell.AppActivate($hemoProcess.Id)
    } catch {
        # Activation is best-effort; the window is normally already foreground.
    }
    Start-Sleep -Milliseconds 250
    if ($hemoProcess.HasExited) {
        throw ("hemo.exe exited right after launch (exit " + $hemoProcess.ExitCode + ").")
    }

    return $session
}

function Stop-LauncherSession {
    param($Session)
    if ($null -eq $Session) { return }
    try {
        $hemo = $Session.HemoProcess
        if ($hemo) {
            try { $hemo.Refresh() } catch { }
            if (-not $hemo.HasExited) {
                try { $hemo.Kill() } catch { }
                try { [void]$hemo.WaitForExit(3000) } catch { }
            }
        }
    } catch {
        # Best-effort cleanup.
    }
    try {
        $launcher = $Session.LauncherProcess
        if ($launcher) {
            try { $launcher.Refresh() } catch { }
            if (-not $launcher.HasExited) {
                try { $launcher.Kill() } catch { }
                try { [void]$launcher.WaitForExit(3000) } catch { }
            }
        }
    } catch {
        # Best-effort cleanup.
    }
}

function Wait-LauncherProcessClean {
    param(
        [Parameter(Mandatory = $true)]$Process,
        [Parameter(Mandatory = $true)][string]$Name,
        [int]$TimeoutMs = 5000
    )
    $exited = $Process.WaitForExit($TimeoutMs)
    Assert-HemoTrue -Condition $exited -Message ($Name + " did not exit within " + $TimeoutMs + " ms.")
    Assert-HemoTrue -Condition ($Process.ExitCode -eq 0) -Message ($Name + " exited with code " + $Process.ExitCode + " (expected 0).")
}

function Wait-LauncherFileContains {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Expected,
        [int]$TimeoutMs = 5000
    )
    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
    while ([DateTime]::UtcNow -lt $deadline) {
        if (Test-Path -LiteralPath $Path) {
            try {
                $text = [System.IO.File]::ReadAllText($Path)
                if ($text.Contains($Expected)) { return }
            } catch {
                # Atomic write rename may briefly race a read; retry until deadline.
            }
        }
        Start-Sleep -Milliseconds 100
    }
    $current = ''
    if (Test-Path -LiteralPath $Path) {
        $current = [System.IO.File]::ReadAllText($Path)
    }
    throw "Timed out waiting for '$Path' to contain '$Expected'. Current content: $current"
}

function New-LauncherTestWorkspace {
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $unique = [Guid]::NewGuid().ToString('N').Substring(0, 8)
    $dir = Join-Path ([System.IO.Path]::GetTempPath()) ("hemo launcher test-" + $stamp + '-' + $unique)
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $filePath = Join-Path $dir 'budget.grid'
    $seed = "hemo 1`nsheet `"Budget`"`n`nA2: text `"Seed`"`n"
    $utf8 = New-Object System.Text.UTF8Encoding -ArgumentList $false
    [System.IO.File]::WriteAllText($filePath, $seed, $utf8)
    return [pscustomobject]@{
        Directory = $dir
        FilePath = $filePath
    }
}

$failure = $null
$sessions = New-Object System.Collections.ArrayList
$workspace = $null
$startHemoPids = @(Get-ProcessIdsByName -Name 'hemo')
$startLauncherPids = @(Get-ProcessIdsByName -Name 'Hemogrid')

try {
    Assert-WinAppReady | Out-Null

    # 1. No-argument launch: Hemogrid.exe opens the Hemogrid window with icon, no visible console, and :q exits cleanly.
    $noArg = Start-HemogridLauncher -Argument ''
    [void]$sessions.Add($noArg)
    Assert-NoNewVisibleConsoleWindow -BeforeHandles $noArg.BeforeConsoleHandles
    Assert-HemoTrue -Condition ([HemogridLauncherWin32]::WindowHasIcon($noArg.Hwnd)) -Message 'Hemogrid window did not receive BIG/SMALL icon via WM_SETICON.'

    Send-HemoKeys -Session $noArg -Keys ':'
    Send-HemoKeys -Session $noArg -Keys 'q'
    Send-HemoKeys -Session $noArg -Keys 'enter'
    $noArgExit = $noArg.HemoProcess.WaitForExit(4000)
    Assert-HemoTrue -Condition $noArgExit -Message 'hemo.exe (no-arg launch) did not exit within 4000 ms after :q enter.'
    Assert-HemoTrue -Condition ($noArg.HemoProcess.ExitCode -eq 0) -Message ("hemo.exe (no-arg launch) exited with code " + $noArg.HemoProcess.ExitCode + " (expected 0).")
    Wait-LauncherProcessClean -Process $noArg.LauncherProcess -Name 'Hemogrid.exe (no-arg)' -TimeoutMs 5000
    Write-Host 'No-arg launch passed: Hemogrid window opened with icon, no visible ConsoleWindowClass, and quit cleanly.'

    # 2. File-argument launch with spaces in the path: edit A1, save, quit, and read A1 back.
    $workspace = New-LauncherTestWorkspace
    $quotedPath = '"' + $workspace.FilePath + '"'
    $fileLaunch = Start-HemogridLauncher -Argument $quotedPath
    [void]$sessions.Add($fileLaunch)
    Assert-NoNewVisibleConsoleWindow -BeforeHandles $fileLaunch.BeforeConsoleHandles
    Assert-HemoTrue -Condition ([HemogridLauncherWin32]::WindowHasIcon($fileLaunch.Hwnd)) -Message 'Hemogrid window (file arg) did not receive BIG/SMALL icon via WM_SETICON.'

    Send-HemoKeys -Session $fileLaunch -Keys 'i'
    Send-HemoText -Session $fileLaunch -Text 'Launched'
    Send-HemoKeys -Session $fileLaunch -Keys 'escape'
    Send-HemoKeys -Session $fileLaunch -Keys ':'
    Send-HemoKeys -Session $fileLaunch -Keys 'w'
    Send-HemoKeys -Session $fileLaunch -Keys 'enter'
    Wait-LauncherFileContains -Path $workspace.FilePath -Expected 'A1: text "Launched"'

    Send-HemoKeys -Session $fileLaunch -Keys ':'
    Send-HemoKeys -Session $fileLaunch -Keys 'q'
    Send-HemoKeys -Session $fileLaunch -Keys 'enter'
    $fileExit = $fileLaunch.HemoProcess.WaitForExit(4000)
    Assert-HemoTrue -Condition $fileExit -Message 'hemo.exe (file-arg launch) did not exit within 4000 ms after :q enter.'
    Assert-HemoTrue -Condition ($fileLaunch.HemoProcess.ExitCode -eq 0) -Message ("hemo.exe (file-arg launch) exited with code " + $fileLaunch.HemoProcess.ExitCode + " (expected 0).")
    Wait-LauncherProcessClean -Process $fileLaunch.LauncherProcess -Name 'Hemogrid.exe (file arg)' -TimeoutMs 5000

    $check = Invoke-HemoCli -Arguments @('check', $workspace.FilePath)
    Assert-HemoTrue -Condition ($check.ExitCode -eq 0) -Message ("hemo check failed (exit " + $check.ExitCode + "): " + $check.Stdout.Trim() + " " + $check.Stderr.Trim())
    Assert-HemoTrue -Condition (($null -ne $check.Json) -and ($check.Json.ok -eq $true)) -Message ("hemo check did not report ok: " + $check.Stdout.Trim())
    Assert-HemoCell -FilePath $workspace.FilePath -Addr 'A1' -InputText 'Launched' -Value 'Launched' -Display 'Launched'
    Write-Host ("File-argument launch passed: A1 confirmed as 'Launched' in " + $workspace.FilePath)
} catch {
    $failure = $_
} finally {
    foreach ($s in @($sessions)) {
        Stop-LauncherSession -Session $s
    }
    if ($null -ne $workspace) {
        try {
            Remove-Item -LiteralPath $workspace.Directory -Recurse -Force -ErrorAction SilentlyContinue
        } catch {
            # Best-effort temp cleanup.
        }
    }
}

if ($null -ne $failure) {
    Write-Host ("LAUNCHER TEST FAILED: " + $failure.Exception.Message) -ForegroundColor Red
    exit 1
}

# 3. Verify clean exits left no orphan hemo.exe or Hemogrid.exe processes.
$orphanHemo = @()
foreach ($proc in @(Get-Process -Name 'hemo' -ErrorAction SilentlyContinue)) {
    if ($startHemoPids -notcontains $proc.Id) { $orphanHemo += $proc }
}
$orphanLauncher = @()
foreach ($proc in @(Get-Process -Name 'Hemogrid' -ErrorAction SilentlyContinue)) {
    if ($startLauncherPids -notcontains $proc.Id) { $orphanLauncher += $proc }
}
if ($orphanHemo.Count -gt 0 -or $orphanLauncher.Count -gt 0) {
    foreach ($proc in @($orphanHemo + $orphanLauncher)) {
        try { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue } catch { }
    }
    Write-Host ("LAUNCHER TEST FAILED: orphan processes left behind (hemo.exe=" + $orphanHemo.Count + ", Hemogrid.exe=" + $orphanLauncher.Count + ").") -ForegroundColor Red
    exit 1
}

Write-Host 'Launcher E2E test passed: clean launches and saves with 0 orphan hemo.exe/Hemogrid.exe processes.'
exit 0
