# Hemogrid WinApp UI test harness.
# Keyboard-only: uses winapp ui send-keys / inspect / screenshot (never pointer automation).
# Windows PowerShell 5.1 compatible, no external PowerShell modules.

$script:RepoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$script:HemoExe = Join-Path $script:RepoRoot 'hemo.exe'
$script:WinAppExe = $null
$script:WinAppTransport = 'send-input'
$script:ActiveSessions = New-Object System.Collections.ArrayList
$script:FallbackArtifactDir = $null

function ConvertTo-CommandLineArgument {
    param([AllowNull()][string]$Argument)
    if ($null -eq $Argument) { $Argument = '' }
    if ($Argument.Length -eq 0) { return '""' }
    if ($Argument -notmatch '[\s"]') { return $Argument }

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    $backslashes = 0
    for ($i = 0; $i -lt $Argument.Length; $i++) {
        $ch = $Argument[$i]
        if ($ch -eq '\') {
            $backslashes += 1
            continue
        }
        if ($ch -eq '"') {
            if ($backslashes -gt 0) {
                [void]$sb.Append(('\' * (2 * $backslashes)))
                $backslashes = 0
            }
            [void]$sb.Append('\"')
            continue
        }
        if ($backslashes -gt 0) {
            [void]$sb.Append(('\' * $backslashes))
            $backslashes = 0
        }
        [void]$sb.Append($ch)
    }
    if ($backslashes -gt 0) {
        [void]$sb.Append(('\' * (2 * $backslashes)))
    }
    [void]$sb.Append('"')
    return $sb.ToString()
}

function Invoke-ProcessCapture {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string[]]$Arguments = @(),
        [string]$WorkingDirectory = $null
    )

    $argParts = @()
    foreach ($a in $Arguments) {
        $argParts += (ConvertTo-CommandLineArgument $a)
    }
    $argLine = $argParts -join ' '

    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $FilePath
    $startInfo.Arguments = $argLine
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.CreateNoWindow = $true
    $utf8 = New-Object System.Text.UTF8Encoding -ArgumentList $false
    $startInfo.StandardOutputEncoding = $utf8
    $startInfo.StandardErrorEncoding = $utf8
    if ($WorkingDirectory) {
        $startInfo.WorkingDirectory = $WorkingDirectory
    }

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $startInfo
    try {
        [void]$process.Start()
        $errTask = $process.StandardError.ReadToEndAsync()
        $stdout = $process.StandardOutput.ReadToEnd()
        $stderr = $errTask.Result
        $process.WaitForExit()
        return [pscustomobject]@{
            ExitCode = $process.ExitCode
            Stdout = $stdout
            Stderr = $stderr
        }
    } finally {
        $process.Dispose()
    }
}

function Resolve-WinAppPath {
    if ($script:WinAppExe -and (Test-Path -LiteralPath $script:WinAppExe)) {
        return $script:WinAppExe
    }

    $cmd = Get-Command winapp -ErrorAction SilentlyContinue
    if ($cmd) {
        $path = $null
        if ($cmd.PSObject.Properties['Path'] -and $cmd.Path) {
            $path = [string]$cmd.Path
        } elseif ($cmd.PSObject.Properties['Source'] -and $cmd.Source) {
            $path = [string]$cmd.Source
        }
        if ($path -and (Test-Path -LiteralPath $path)) {
            $script:WinAppExe = $path
            return $path
        }
    }

    $candidates = @()
    if ($env:LOCALAPPDATA) {
        $candidates += (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winapp.exe')
        $candidates += (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\winapp.exe')
    }
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate)) {
            $dir = Split-Path -Parent $candidate
            if ($env:PATH -notlike "*$dir*") {
                $env:PATH = "$dir;$env:PATH"
            }
            $script:WinAppExe = $candidate
            return $candidate
        }
    }
    return $null
}

function Resolve-BloodPath {
    if ($env:BLOOD_EXE -and (Test-Path -LiteralPath $env:BLOOD_EXE)) {
        return $env:BLOOD_EXE
    }
    foreach ($name in @('blood.exe', 'blood')) {
        $cmd = Get-Command $name -ErrorAction SilentlyContinue
        if ($cmd) {
            $path = $null
            if ($cmd.PSObject.Properties['Path'] -and $cmd.Path) {
                $path = [string]$cmd.Path
            } elseif ($cmd.PSObject.Properties['Source'] -and $cmd.Source) {
                $path = [string]$cmd.Source
            }
            if ($path -and (Test-Path -LiteralPath $path)) {
                return $path
            }
        }
    }
    $candidates = @(
        (Join-Path $script:RepoRoot 'blood.exe'),
        (Join-Path $env:USERPROFILE 'blood-win\blood.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\blood\blood.exe')
    )
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate)) {
            return $candidate
        }
    }
    return $null
}

function Get-HemoRunArtifactDir {
    $dir = $env:HEMO_WINAPP_RUN_DIR
    if (-not $dir) {
        if (-not $script:FallbackArtifactDir) {
            $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
            $base = Join-Path $script:RepoRoot 'tests\winapp\artifacts'
            $script:FallbackArtifactDir = Join-Path $base ("manual-$stamp-$PID")
        }
        $dir = $script:FallbackArtifactDir
    }
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }
    return $dir
}

function Assert-WinAppTrue {
    param(
        [Parameter(Mandatory = $true)][bool]$Condition,
        [string]$Message = 'assertion failed'
    )
    if ($Condition) { return }

    foreach ($active in @($script:ActiveSessions)) {
        try {
            if ($active -and $active.Process -and -not $active.Process.HasExited) {
                $shot = Save-HemoScreenshot -Session $active -Name ('failure-' + (Get-Date -Format 'HHmmss-fff'))
                Write-Host "Saved failure screenshot: $shot"
                break
            }
        } catch {
            # Screenshot capture on failure is best-effort.
        }
    }
    throw "ASSERTION FAILED: $Message"
}

function Assert-HemoTrue {
    param(
        [Parameter(Mandatory = $true)][bool]$Condition,
        [string]$Message = 'assertion failed'
    )
    Assert-WinAppTrue -Condition $Condition -Message $Message
}

function Assert-WinAppReady {
    param([switch]$Build)

    $winapp = Resolve-WinAppPath
    if (-not $winapp) {
        throw "winapp CLI not found on PATH. Install it with: winget install Microsoft.winappcli --source winget ; then open a fresh shell or add '$env:LOCALAPPDATA\Microsoft\WindowsApps' to PATH."
    }
    $env:WINAPP_CLI_TELEMETRY_OPTOUT = '1'

    $version = Invoke-ProcessCapture -FilePath $winapp -Arguments @('--version')
    if ($version.ExitCode -ne 0) {
        throw "winapp --version failed (exit $($version.ExitCode)): $($version.Stdout.Trim()) $($version.Stderr.Trim())"
    }

    if ($Build) {
        $blood = Resolve-BloodPath
        if (-not $blood) {
            throw "blood.exe not found (looked on PATH, '$script:RepoRoot\blood.exe', '$env:USERPROFILE\blood-win\blood.exe'). Set BLOOD_EXE or install Blood before using -Build."
        }
        $buildResult = Invoke-ProcessCapture -FilePath $blood -Arguments @('build', 'cli.main', '-o', 'hemo.exe') -WorkingDirectory $script:RepoRoot
        $buildText = ($buildResult.Stdout + $buildResult.Stderr).Trim()
        if ($buildResult.ExitCode -ne 0) {
            throw "blood build cli.main -o hemo.exe failed (exit $($buildResult.ExitCode)): $buildText"
        }
        if ($buildText.Length -gt 0) {
            Write-Host $buildText
        }
        $launcherScript = Join-Path $script:RepoRoot 'scripts\build-windows.ps1'
        if (Test-Path -LiteralPath $launcherScript -PathType Leaf) {
            $psExe = Join-Path $PSHOME 'powershell.exe'
            if (-not (Test-Path -LiteralPath $psExe)) {
                $psExe = 'powershell.exe'
            }
            $launcherResult = Invoke-ProcessCapture -FilePath $psExe -Arguments @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $launcherScript, '-SkipHemoBuild') -WorkingDirectory $script:RepoRoot
            $launcherText = ($launcherResult.Stdout + $launcherResult.Stderr).Trim()
            if ($launcherResult.ExitCode -ne 0) {
                throw "scripts/build-windows.ps1 failed (exit $($launcherResult.ExitCode)): $launcherText"
            }
            if ($launcherText.Length -gt 0) {
                Write-Host $launcherText
            }
        }
    }

    if (-not (Test-Path -LiteralPath $script:HemoExe)) {
        throw "hemo.exe not found at '$script:HemoExe'. Build it with 'blood.exe build cli.main -o hemo.exe' from the repository root, or run the test runner with -Build."
    }

    return [pscustomobject]@{
        WinApp = $winapp
        HemoExe = $script:HemoExe
        Version = $version.Stdout.Trim()
    }
}

function New-HemoTestWorkspace {
    param(
        [string]$Name = 'hemo',
        [string]$SeedContent,
        [string]$FileName = 'test.hemo'
    )

    $safe = ($Name -replace '[^A-Za-z0-9._-]', '-')
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $unique = [Guid]::NewGuid().ToString('N').Substring(0, 8)
    $dir = Join-Path ([System.IO.Path]::GetTempPath()) ("hemo-winapp-$safe-$stamp-$unique")
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $filePath = Join-Path $dir $FileName

    if ($PSBoundParameters.ContainsKey('SeedContent')) {
        if ($null -eq $SeedContent) { $SeedContent = '' }
        $utf8 = New-Object System.Text.UTF8Encoding -ArgumentList $false
        [System.IO.File]::WriteAllText($filePath, $SeedContent, $utf8)
    }

    return [pscustomobject]@{
        Directory = $dir
        FilePath = $filePath
    }
}

function Start-HemoSession {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [int]$TimeoutMs = 8000
    )

    if (-not (Test-Path -LiteralPath $script:HemoExe)) {
        throw "hemo.exe not found at '$script:HemoExe'. Run Assert-WinAppReady first."
    }
    if (-not (Test-Path -LiteralPath $FilePath)) {
        throw "Workbook file not found: $FilePath"
    }
    $winapp = Resolve-WinAppPath
    if (-not $winapp) {
        throw "winapp CLI not found. Run Assert-WinAppReady first."
    }
    $env:WINAPP_CLI_TELEMETRY_OPTOUT = '1'

    $fullPath = [System.IO.Path]::GetFullPath($FilePath)
    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $script:HemoExe
    $startInfo.Arguments = 'ui ' + (ConvertTo-CommandLineArgument $fullPath)
    $startInfo.WorkingDirectory = $script:RepoRoot
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $process = [System.Diagnostics.Process]::Start($startInfo)

    try {
        $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
        $hwnd = [Int64]0
        while ([DateTime]::UtcNow -lt $deadline) {
            if ($process.HasExited) {
                throw "hemo.exe exited before opening the Hemogrid window (exit $($process.ExitCode))."
            }
            $process.Refresh()
            if ($process.MainWindowHandle -ne [IntPtr]::Zero -and ($process.MainWindowTitle -eq 'Hemogrid' -or $process.MainWindowTitle -like 'Hemogrid - *')) {
                $hwnd = $process.MainWindowHandle.ToInt64()
                break
            }
            Start-Sleep -Milliseconds 100
        }
        if ($hwnd -eq 0) {
            throw "Timed out after $TimeoutMs ms waiting for the Hemogrid window."
        }

        $ready = $false
        while ([DateTime]::UtcNow -lt $deadline) {
            if ($process.HasExited) {
                throw "hemo.exe exited while waiting for the window to become ready (exit $($process.ExitCode))."
            }
            $inspect = Invoke-ProcessCapture -FilePath $winapp -Arguments @('ui', 'inspect', '-w', "$hwnd")
            if ($inspect.ExitCode -eq 0 -and ($inspect.Stdout -match 'Hemogrid')) {
                $ready = $true
                break
            }
            Start-Sleep -Milliseconds 100
        }
        if (-not $ready) {
            throw "Timed out after $TimeoutMs ms waiting for winapp to connect to the Hemogrid window (HWND $hwnd)."
        }

        # Bring the freshly launched window to the foreground so OS-wide key injection lands in it.
        try {
            $shell = New-Object -ComObject WScript.Shell
            [void]$shell.AppActivate($process.Id)
        } catch {
            # AppActivate is best-effort; the window is normally already foreground.
        }
        Start-Sleep -Milliseconds 250
        if ($process.HasExited) {
            throw "hemo.exe exited right after launch (exit $($process.ExitCode))."
        }

        $session = [pscustomobject]@{
            Process = $process
            Pid = $process.Id
            Hwnd = $hwnd
            FilePath = $fullPath
            ArtifactDir = (Get-HemoRunArtifactDir)
        }
        [void]$script:ActiveSessions.Add($session)
        return $session
    } catch {
        try {
            if ($process -and -not $process.HasExited) {
                $process.Kill()
                [void]$process.WaitForExit(3000)
            }
        } catch {
            # Best-effort cleanup.
        }
        throw
    }
}

function Stop-HemoSession {
    param($Session)

    if ($null -eq $Session) { return }
    try {
        $process = $Session.Process
        if ($process) {
            try {
                $process.Refresh()
            } catch {
                # Process object may already be gone.
            }
            if (-not $process.HasExited) {
                try {
                    [void]$process.CloseMainWindow()
                } catch {
                    # Fall through to force stop.
                }
                try {
                    [void]$process.WaitForExit(1000)
                } catch {
                    # Ignore and check exited state below.
                }
                if (-not $process.HasExited) {
                    try {
                        $process.Kill()
                    } catch {
                        # Fall through to Stop-Process.
                    }
                    try {
                        [void]$process.WaitForExit(3000)
                    } catch {
                        # Ignore.
                    }
                }
            }
            try {
                $process.Refresh()
            } catch {
                # Ignore.
            }
            if (-not $process.HasExited -and $Session.Pid) {
                try {
                    Stop-Process -Id $Session.Pid -Force -ErrorAction SilentlyContinue
                } catch {
                    # Ignore.
                }
            }
        }
    } finally {
        $remaining = New-Object System.Collections.ArrayList
        foreach ($active in $script:ActiveSessions) {
            if ($active.Pid -ne $Session.Pid) {
                [void]$remaining.Add($active)
            }
        }
        $script:ActiveSessions = $remaining
    }
}

function Send-HemoKeys {
    param(
        [Parameter(Mandatory = $true)]$Session,
        [Parameter(Mandatory = $true)][string]$Keys,
        [int]$DelayMs = 120
    )

    $winapp = Resolve-WinAppPath
    if (-not $winapp) {
        throw "winapp CLI not found. Run Assert-WinAppReady first."
    }
    $result = Invoke-ProcessCapture -FilePath $winapp -Arguments @('ui', 'send-keys', $Keys, '-w', "$($Session.Hwnd)", '--via', $script:WinAppTransport)
    if ($result.ExitCode -ne 0) {
        throw "winapp ui send-keys failed (exit $($result.ExitCode)) for keys '$Keys': $($result.Stdout.Trim()) $($result.Stderr.Trim())"
    }
    if ($DelayMs -gt 0) {
        Start-Sleep -Milliseconds $DelayMs
    }
}

function Send-HemoText {
    param(
        [Parameter(Mandatory = $true)]$Session,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        [int]$DelayMs = 120
    )

    if ($Text.Length -eq 0) { return }
    $winapp = Resolve-WinAppPath
    if (-not $winapp) {
        throw "winapp CLI not found. Run Assert-WinAppReady first."
    }
    $result = Invoke-ProcessCapture -FilePath $winapp -Arguments @('ui', 'send-keys', $Text, '-w', "$($Session.Hwnd)", '--via', $script:WinAppTransport, '--verbatim')
    if ($result.ExitCode -ne 0) {
        throw "winapp ui send-keys --verbatim failed (exit $($result.ExitCode)) for text '$Text': $($result.Stdout.Trim()) $($result.Stderr.Trim())"
    }
    if ($DelayMs -gt 0) {
        Start-Sleep -Milliseconds $DelayMs
    }
}

function Get-HemoUiTree {
    param([Parameter(Mandatory = $true)]$Session)

    $winapp = Resolve-WinAppPath
    if (-not $winapp) {
        throw "winapp CLI not found. Run Assert-WinAppReady first."
    }
    $result = Invoke-ProcessCapture -FilePath $winapp -Arguments @('ui', 'inspect', '-w', "$($Session.Hwnd)", '--depth', '8')
    if ($result.ExitCode -ne 0) {
        throw "winapp ui inspect failed (exit $($result.ExitCode)): $($result.Stdout.Trim()) $($result.Stderr.Trim())"
    }
    return $result.Stdout
}

function Save-HemoScreenshot {
    param(
        [Parameter(Mandatory = $true)]$Session,
        [Parameter(Mandatory = $true)][string]$Name
    )

    $winapp = Resolve-WinAppPath
    if (-not $winapp) {
        throw "winapp CLI not found. Run Assert-WinAppReady first."
    }
    $dir = $Session.ArtifactDir
    if (-not $dir) { $dir = Get-HemoRunArtifactDir }
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }
    $fileName = $Name
    if ($fileName -notmatch '\.png$') {
        $fileName = $fileName + '.png'
    }
    $path = Join-Path $dir $fileName
    $result = Invoke-ProcessCapture -FilePath $winapp -Arguments @('ui', 'screenshot', '-w', "$($Session.Hwnd)", '-o', $path)
    if ($result.ExitCode -ne 0) {
        throw "winapp ui screenshot failed (exit $($result.ExitCode)): $($result.Stdout.Trim()) $($result.Stderr.Trim())"
    }
    if (-not (Test-Path -LiteralPath $path)) {
        throw "winapp ui screenshot reported success but did not write '$path'."
    }
    return $path
}

function Invoke-HemoCli {
    param([Parameter(Mandatory = $true)][string[]]$Arguments)

    $result = Invoke-ProcessCapture -FilePath $script:HemoExe -Arguments $Arguments -WorkingDirectory $script:RepoRoot
    $json = $null
    $text = $result.Stdout.Trim()
    if ($text.Length -gt 0) {
        try {
            $json = $text | ConvertFrom-Json
        } catch {
            $json = $null
        }
    }
    return [pscustomobject]@{
        ExitCode = $result.ExitCode
        Stdout = $result.Stdout
        Stderr = $result.Stderr
        Json = $json
    }
}

function Read-HemoRange {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(Mandatory = $true)][string]$Range,
        [string]$Sheet = ''
    )

    $cliArgs = @('read', $FilePath, '--range', $Range)
    if ($Sheet.Length -gt 0) {
        $cliArgs += @('--sheet', $Sheet)
    }
    $result = Invoke-HemoCli -Arguments $cliArgs
    if ($result.ExitCode -ne 0 -or $null -eq $result.Json -or -not $result.Json.ok) {
        throw "hemo read failed for '$FilePath' range '$Range' (exit $($result.ExitCode)): $($result.Stdout.Trim()) $($result.Stderr.Trim())"
    }

    $map = @{}
    $cells = $result.Json.data.cells
    if ($null -ne $cells) {
        foreach ($cell in @($cells)) {
            if ($null -eq $cell) { continue }
            $key = ([string]$cell.addr).ToUpperInvariant()
            $map[$key] = $cell
        }
    }
    return $map
}

function Get-HemoCellInputText {
    param($Cell)

    if ($null -eq $Cell -or $null -eq $Cell.input) { return $null }
    $kind = [string]$Cell.input.kind
    $value = $Cell.input.value
    if ($kind -eq 'text' -or $kind -eq 'formula') {
        return [string]$value
    }
    if ($kind -eq 'number') {
        return [Convert]::ToString([double]$value, [System.Globalization.CultureInfo]::InvariantCulture)
    }
    if ($kind -eq 'bool') {
        if ([bool]$value) { return 'true' }
        return 'false'
    }
    return [string]$value
}

function Test-HemoCellValueMatch {
    param($Cell, $Expected)

    if ($null -eq $Cell -or $null -eq $Cell.value) { return $false }
    $kind = [string]$Cell.value.kind
    $actual = $Cell.value.value

    if ($kind -eq 'number') {
        try {
            $expectedNumber = [double]$Expected
            return ([double]$actual) -eq $expectedNumber
        } catch {
            return $false
        }
    }
    if ($kind -eq 'bool') {
        if ($Expected -is [bool]) {
            return ([bool]$actual) -eq ([bool]$Expected)
        }
        $text = ([string]$Expected).ToLowerInvariant()
        if ($text -eq 'true') { return ([bool]$actual) -eq $true }
        if ($text -eq 'false') { return ([bool]$actual) -eq $false }
        return $false
    }
    if ($kind -eq 'text') {
        return ([string]$actual) -ceq ([string]$Expected)
    }
    return ([string]$actual) -ceq ([string]$Expected)
}

function Assert-HemoCell {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(Mandatory = $true)][string]$Addr,
        [string]$InputText,
        [object]$Value,
        [string]$Display,
        [string]$ErrorCode,
        [string]$Sheet = ''
    )

    $bound = $PSBoundParameters
    $cell = $null
    $cells = Read-HemoRange -FilePath $FilePath -Range $Addr.ToUpperInvariant() -Sheet $Sheet
    $key = $Addr.ToUpperInvariant()
    if ($cells.ContainsKey($key)) {
        $cell = $cells[$key]
    }
    if ($null -eq $cell) {
        Assert-HemoTrue -Condition $false -Message "cell $Addr is empty or absent in '$FilePath'"
    }
    $actualJson = $cell | ConvertTo-Json -Compress -Depth 10

    if ($bound.ContainsKey('InputText')) {
        $actualInput = Get-HemoCellInputText $cell
        Assert-HemoTrue -Condition (([string]$actualInput) -ceq ([string]$InputText)) -Message "cell $Addr input text expected '$InputText' but was '$actualInput' (cell: $actualJson)"
    }
    if ($bound.ContainsKey('Value')) {
        $match = Test-HemoCellValueMatch -Cell $cell -Expected $Value
        Assert-HemoTrue -Condition $match -Message "cell $Addr value expected '$Value' (cell: $actualJson)"
    }
    if ($bound.ContainsKey('Display')) {
        Assert-HemoTrue -Condition (([string]$cell.display) -ceq ([string]$Display)) -Message "cell $Addr display expected '$Display' but was '$($cell.display)' (cell: $actualJson)"
    }
    if ($bound.ContainsKey('ErrorCode')) {
        $actualError = $null
        if ($cell.PSObject.Properties['error'] -and $cell.error) {
            $actualError = [string]$cell.error
        } elseif ($null -ne $cell.value -and [string]$cell.value.kind -eq 'error') {
            $actualError = [string]$cell.value.value
        }
        Assert-HemoTrue -Condition (([string]$actualError) -ceq ([string]$ErrorCode)) -Message "cell $Addr error code expected '$ErrorCode' but was '$actualError' (cell: $actualJson)"
    }
}

Export-ModuleMember -Function @(
    'Assert-WinAppReady',
    'New-HemoTestWorkspace',
    'Start-HemoSession',
    'Stop-HemoSession',
    'Send-HemoKeys',
    'Send-HemoText',
    'Save-HemoScreenshot',
    'Get-HemoUiTree',
    'Invoke-HemoCli',
    'Read-HemoRange',
    'Assert-HemoCell',
    'Assert-HemoTrue'
)
