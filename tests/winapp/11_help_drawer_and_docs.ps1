$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'HemogridWinApp.psm1') -Force

function Send-HemoCommand {
    param(
        [Parameter(Mandatory = $true)]$Session,
        [Parameter(Mandatory = $true)][string]$Command
    )

    Send-HemoKeys -Session $Session -Keys ':'
    Send-HemoText -Session $Session -Text $Command
    Send-HemoKeys -Session $Session -Keys 'enter'
}

function Resolve-HemoWinAppPath {
    $cmd = Get-Command winapp -ErrorAction SilentlyContinue
    if ($cmd) {
        if ($cmd.PSObject.Properties['Path'] -and $cmd.Path) { return [string]$cmd.Path }
        if ($cmd.PSObject.Properties['Source'] -and $cmd.Source) { return [string]$cmd.Source }
    }
    $candidates = @(
        (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winapp.exe'),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\winapp.exe')
    )
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate)) { return $candidate }
    }
    throw 'winapp CLI not found for deep UI tree inspection.'
}

function Get-HemoUiTreeDeep {
    param([Parameter(Mandatory = $true)]$Session)

    $winapp = Resolve-HemoWinAppPath
    $env:WINAPP_CLI_TELEMETRY_OPTOUT = '1'
    $output = & $winapp ui inspect -w "$($Session.Hwnd)" --depth 8 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw ("winapp ui inspect --depth 8 failed (exit " + $LASTEXITCODE + "): " + (($output | Out-String).Trim()))
    }
    return (($output | Out-String).Trim())
}

function Wait-HemoUiTree {
    param(
        [Parameter(Mandatory = $true)]$Session,
        [Parameter(Mandatory = $true)][string]$Pattern,
        [switch]$Absent,
        [int]$TimeoutMs = 4000
    )

    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
    $tree = ''
    while ([DateTime]::UtcNow -lt $deadline) {
        $tree = Get-HemoUiTreeDeep -Session $Session
        $matched = ($tree -match $Pattern)
        if ($Absent) {
            if (-not $matched) { return $tree }
        } else {
            if ($matched) { return $tree }
        }
        Start-Sleep -Milliseconds 100
    }

    $mode = if ($Absent) { 'absent' } else { 'present' }
    throw "Timed out waiting for UI tree pattern '$Pattern' to be $mode. Last tree: $tree"
}

function Assert-HemoTreeContains {
    param(
        [Parameter(Mandatory = $true)][string]$Tree,
        [Parameter(Mandatory = $true)][string]$Value
    )

    Assert-HemoTrue -Condition ($Tree.Contains($Value)) -Message ("UI tree missing expected text '" + $Value + "'. Tree: " + $Tree)
}

function Assert-HemoCheckOk {
    param([Parameter(Mandatory = $true)][string]$WorkbookPath)

    $check = Invoke-HemoCli -Arguments @('check', $WorkbookPath)
    Assert-HemoTrue -Condition ($check.ExitCode -eq 0) -Message ("hemo check failed (exit " + $check.ExitCode + "): " + $check.Stdout.Trim() + " " + $check.Stderr.Trim())
    Assert-HemoTrue -Condition (($null -ne $check.Json) -and ($check.Json.ok -eq $true)) -Message ("hemo check did not report ok: " + $check.Stdout.Trim())
}

function New-HelpDrawerSeed {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('hemo 1')
    $lines.Add('sheet "HelpDrawer"')
    $lines.Add('')
    for ($r = 1; $r -le 40; $r++) {
        $lines.Add(('A{0}: text "Row {0}"' -f $r))
        $lines.Add(('B{0}: number {1}' -f $r, ($r * 10)))
        $lines.Add(('C{0}: formula "=B{0}*2"' -f $r))
        $lines.Add(('D{0}: text "item-{0:D2}"' -f $r))
    }
    return (($lines -join "`n") + "`n")
}

function Invoke-TestHelpDrawerAndDocs {
    $session = $null
    $capture = ($env:HEMO_WINAPP_CAPTURE -eq '1')
    $seed = New-HelpDrawerSeed
    $workspace = New-HemoTestWorkspace -Name '11-help-drawer' -SeedContent $seed
    $workbook = $workspace.FilePath

    try {
        $session = Start-HemoSession -FilePath $workbook

        # ? opens the multi-column Key Reference drawer over the populated grid.
        Send-HemoKeys -Session $session -Keys '?'
        [void](Wait-HemoUiTree -Session $session -Pattern 'Filter key reference')
        $fullTree = Get-HemoUiTreeDeep -Session $session
        Assert-HemoTreeContains -Tree $fullTree -Value 'Key reference'
        Assert-HemoTreeContains -Tree $fullTree -Value 'Filter key reference'
        Assert-HemoTreeContains -Tree $fullTree -Value 'NAVIGATION'
        Assert-HemoTreeContains -Tree $fullTree -Value 'EDITING & VISUAL'
        Assert-HemoTreeContains -Tree $fullTree -Value 'SHEETS & VIEW'
        Assert-HemoTreeContains -Tree $fullTree -Value 'COMMANDS & MODES'
        if ($capture) {
            [void](Save-HemoScreenshot -Session $session -Name '11-help-drawer-full')
        }

        # Typing "sheet" filters the drawer to SHEETS & VIEW entries.
        Send-HemoText -Session $session -Text 'sheet'
        [void](Wait-HemoUiTree -Session $session -Pattern 'Move active cell' -Absent)
        $filteredTree = Get-HemoUiTreeDeep -Session $session
        Assert-HemoTreeContains -Tree $filteredTree -Value 'SHEETS & VIEW'
        Assert-HemoTreeContains -Tree $filteredTree -Value ':sheet-new'
        Assert-HemoTrue -Condition (-not ($filteredTree.Contains('Move active cell'))) -Message ("help filter 'sheet' did not hide unrelated entries. Tree: " + $filteredTree)
        if ($capture) {
            [void](Save-HemoScreenshot -Session $session -Name '11-help-drawer-filtered')
        }

        # Esc closes the drawer without touching workbook contents.
        Send-HemoKeys -Session $session -Keys 'escape'
        [void](Wait-HemoUiTree -Session $session -Pattern 'Filter key reference' -Absent)
        $closedTree = Get-HemoUiTreeDeep -Session $session
        Assert-HemoTreeContains -Tree $closedTree -Value 'Hemogrid'
        Assert-HemoTrue -Condition (-not ($closedTree.Contains('Filter key reference'))) -Message ("Help drawer stayed open after Esc. Tree: " + $closedTree)

        # Ctrl+H opens the Help menu with four entries: Key Reference, Command Help,
        # Shortcuts Guide (HTML) and Functions Guide (HTML). Blood renders menu
        # labels as decorative nodes, so the UIA tree omits the dropdown labels;
        # capture the menu screenshot for visual inspection and prove the menu is
        # active by navigating to its first item (Key Reference) and opening the
        # Help drawer with Enter. The two HTML guide entries are never activated
        # here so no external browser window is spawned.
        Send-HemoKeys -Session $session -Keys 'ctrl+h'
        Start-Sleep -Milliseconds 250
        $menuTree = Get-HemoUiTreeDeep -Session $session
        Assert-HemoTreeContains -Tree $menuTree -Value 'Hemogrid'
        Assert-HemoTrue -Condition (-not ($menuTree.Contains('Filter key reference'))) -Message ("Help drawer opened before the Help menu item was activated. Tree: " + $menuTree)
        if ($capture) {
            [void](Save-HemoScreenshot -Session $session -Name '11-help-menu')
        }
        Send-HemoKeys -Session $session -Keys 'down'
        Send-HemoKeys -Session $session -Keys 'down'
        Send-HemoKeys -Session $session -Keys 'down'
        Send-HemoKeys -Session $session -Keys 'up'
        Send-HemoKeys -Session $session -Keys 'up'
        Send-HemoKeys -Session $session -Keys 'up'
        Send-HemoKeys -Session $session -Keys 'enter'
        [void](Wait-HemoUiTree -Session $session -Pattern 'Filter key reference')

        # Esc closes the drawer opened from the Help menu, then Ctrl+H + Esc closes
        # the menu and :q quits cleanly without touching workbook contents.
        Send-HemoKeys -Session $session -Keys 'escape'
        [void](Wait-HemoUiTree -Session $session -Pattern 'Filter key reference' -Absent)
        Send-HemoKeys -Session $session -Keys 'ctrl+h'
        Start-Sleep -Milliseconds 150
        Send-HemoKeys -Session $session -Keys 'escape'
        Start-Sleep -Milliseconds 150
        Send-HemoCommand -Session $session -Command 'q'
        $exited = $session.Process.WaitForExit(3000)
        Assert-HemoTrue -Condition $exited -Message 'hemo.exe did not exit within 3000 ms after :q enter.'
        $exitCode = $session.Process.ExitCode
        Assert-HemoTrue -Condition ($exitCode -eq 0) -Message ("hemo.exe exited with code " + $exitCode + " (expected 0).")

        # The workbook was never edited; verify it still loads and evaluates.
        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoCell -FilePath $workbook -Addr 'A1' -InputText 'Row 1' -Value 'Row 1' -Display 'Row 1'
        Assert-HemoCell -FilePath $workbook -Addr 'C40' -InputText '=B40*2' -Value 800 -Display '800'
        Assert-HemoCell -FilePath $workbook -Addr 'D40' -InputText 'item-40' -Value 'item-40' -Display 'item-40'
    } finally {
        if ($null -ne $session) {
            Stop-HemoSession -Session $session
        }
    }
}

try {
    Assert-WinAppReady | Out-Null
} catch {
    Write-Host ("SETUP FAILED: " + $_.Exception.Message) -ForegroundColor Red
    exit 1
}

$cases = @(
    @{ Name = 'HelpDrawerAndDocs'; Run = { Invoke-TestHelpDrawerAndDocs } }
)

$passed = 0
$failed = 0
$failures = @()

foreach ($case in $cases) {
    try {
        & $case.Run
        Write-Host ("PASS " + $case.Name)
        $passed += 1
    } catch {
        $message = $_.Exception.Message
        Write-Host ("FAIL " + $case.Name + ": " + $message) -ForegroundColor Red
        $failures += ($case.Name + ': ' + $message)
        $failed += 1
    }
}

Write-Host ("Help drawer and docs summary: " + $passed + " passed, " + $failed + " failed, " + $cases.Count + " total")
if ($failed -gt 0) {
    foreach ($f in $failures) {
        Write-Host ("  - " + $f) -ForegroundColor Red
    }
    exit 1
}
exit 0
