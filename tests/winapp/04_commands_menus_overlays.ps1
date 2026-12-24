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

function Wait-HemoFileText {
    param(
        [Parameter(Mandatory = $true)][string]$WorkbookPath,
        [string]$ExpectedText = '',
        [string]$ForbiddenText = '',
        [int]$TimeoutMs = 5000
    )

    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
    while ([DateTime]::UtcNow -lt $deadline) {
        if (Test-Path -LiteralPath $WorkbookPath) {
            try {
                $text = [System.IO.File]::ReadAllText($WorkbookPath)
                $matchesExpected = ($ExpectedText.Length -eq 0) -or $text.Contains($ExpectedText)
                $matchesForbidden = ($ForbiddenText.Length -eq 0) -or (-not $text.Contains($ForbiddenText))
                if ($matchesExpected -and $matchesForbidden) { return }
            } catch {
                # Atomic write rename may briefly race a read; retry until deadline.
            }
        }
        Start-Sleep -Milliseconds 100
    }

    $current = ''
    if (Test-Path -LiteralPath $WorkbookPath) {
        $current = [System.IO.File]::ReadAllText($WorkbookPath)
    }
    throw "Timed out waiting for saved workbook '$WorkbookPath' (expected '$ExpectedText', forbidden '$ForbiddenText'). Current content: $current"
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
        $tree = Get-HemoUiTree -Session $Session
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

function Assert-HemoFileCanonical {
    param(
        [Parameter(Mandatory = $true)][string]$WorkbookPath,
        [Parameter(Mandatory = $true)][string]$ExpectedText
    )

    $raw = [System.IO.File]::ReadAllText($WorkbookPath)
    $actual = $raw.Replace("`r`n", "`n").Replace("`r", "`n")
    $expected = $ExpectedText.Replace("`r`n", "`n").Replace("`r", "`n")
    Assert-HemoTrue -Condition ($actual -ceq $expected) -Message ("canonical workbook content mismatch for '" + $WorkbookPath + "'.`nExpected:`n" + $expected + "`nActual:`n" + $actual)
}

function Assert-HemoCheckOk {
    param([Parameter(Mandatory = $true)][string]$WorkbookPath)

    $check = Invoke-HemoCli -Arguments @('check', $WorkbookPath)
    Assert-HemoTrue -Condition ($check.ExitCode -eq 0) -Message ("hemo check failed (exit " + $check.ExitCode + "): " + $check.Stdout.Trim() + " " + $check.Stderr.Trim())
    Assert-HemoTrue -Condition (($null -ne $check.Json) -and ($check.Json.ok -eq $true)) -Message ("hemo check did not report ok: " + $check.Stdout.Trim())
}

function Assert-HemoCellKind {
    param(
        [Parameter(Mandatory = $true)][string]$WorkbookPath,
        [Parameter(Mandatory = $true)][string]$Addr,
        [Parameter(Mandatory = $true)][string]$InputKind,
        [string]$ValueKind = ''
    )

    $cells = Read-HemoRange -FilePath $WorkbookPath -Range $Addr
    $key = $Addr.ToUpperInvariant()
    Assert-HemoTrue -Condition ($cells.ContainsKey($key)) -Message ("cell $Addr is absent from '$WorkbookPath'")
    $cell = $cells[$key]
    $actualInputKind = [string]$cell.input.kind
    Assert-HemoTrue -Condition ($actualInputKind -ceq $InputKind) -Message ("cell $Addr input kind expected '$InputKind' but was '$actualInputKind'")
    if ($ValueKind.Length -gt 0) {
        $actualValueKind = [string]$cell.value.kind
        Assert-HemoTrue -Condition ($actualValueKind -ceq $ValueKind) -Message ("cell $Addr value kind expected '$ValueKind' but was '$actualValueKind'")
    }
}

function Assert-HemoCellAbsent {
    param(
        [Parameter(Mandatory = $true)][string]$WorkbookPath,
        [Parameter(Mandatory = $true)][string]$Addr
    )

    $cells = Read-HemoRange -FilePath $WorkbookPath -Range $Addr
    $key = $Addr.ToUpperInvariant()
    Assert-HemoTrue -Condition (-not $cells.ContainsKey($key)) -Message ("cell $Addr expected to be empty but was present in '$WorkbookPath'")
}

function Assert-HemoRangeCellCount {
    param(
        [Parameter(Mandatory = $true)][string]$WorkbookPath,
        [Parameter(Mandatory = $true)][string]$Range,
        [Parameter(Mandatory = $true)][int]$ExpectedCount
    )

    $cells = Read-HemoRange -FilePath $WorkbookPath -Range $Range
    $keys = @($cells.Keys | Sort-Object)
    $actualCount = $cells.Count
    Assert-HemoTrue -Condition ($actualCount -eq $ExpectedCount) -Message ("expected $ExpectedCount populated cell(s) in $Range but found $actualCount (" + ($keys -join ', ') + ")")
}

function Invoke-TestCommandBarAndCompletion {
    $session = $null
    $seed = @'
hemo 1
sheet "Commands"
'@
    $workspace = New-HemoTestWorkspace -Name '04-command-bar' -SeedContent ($seed + "`n")
    $workbook = $workspace.FilePath

    try {
        $session = Start-HemoSession -FilePath $workbook

        Send-HemoCommand -Session $session -Command 'set B2 42'

        # :goto moves the active cell; typing at C5 verifies the jump.
        Send-HemoCommand -Session $session -Command 'goto C5'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'at-c5'
        Send-HemoKeys -Session $session -Keys 'escape'

        Send-HemoCommand -Session $session -Command 'width B 20'
        Send-HemoCommand -Session $session -Command 'height 2 28'
        Send-HemoCommand -Session $session -Command 'format B2 currency'

        # Tab completes the command name: :for<Tab> -> :format.
        Send-HemoKeys -Session $session -Keys ':'
        Send-HemoText -Session $session -Text 'for'
        [void](Wait-HemoUiTree -Session $session -Pattern 'value="for"')
        Send-HemoKeys -Session $session -Keys 'tab'
        [void](Wait-HemoUiTree -Session $session -Pattern 'value="format"')
        Send-HemoText -Session $session -Text ' B2 bold'
        Send-HemoKeys -Session $session -Keys 'enter'

        # Esc cancels a partial command without executing it.
        Send-HemoKeys -Session $session -Keys ':'
        Send-HemoText -Session $session -Text 'set B2 999'
        [void](Wait-HemoUiTree -Session $session -Pattern 'value="set B2 999"')
        Send-HemoKeys -Session $session -Keys 'escape'
        [void](Wait-HemoUiTree -Session $session -Pattern 'Edit ":"' -Absent)

        Send-HemoCommand -Session $session -Command 'w'
        Wait-HemoFileText -WorkbookPath $workbook -ExpectedText 'B2: number 42' -ForbiddenText '999'

        $expected = @'
hemo 1
sheet "Commands"

B2: number 42
C5: text "at-c5"
format B2 currency
format B2 bold
width B 20
height 2 28
'@
        Assert-HemoFileCanonical -WorkbookPath $workbook -ExpectedText ($expected + "`n")
        Assert-HemoCheckOk -WorkbookPath $workbook

        Assert-HemoRangeCellCount -WorkbookPath $workbook -Range 'A1:C5' -ExpectedCount 2
        Assert-HemoCell -FilePath $workbook -Addr 'B2' -InputText '42' -Value 42 -Display '$42.00'
        Assert-HemoCell -FilePath $workbook -Addr 'C5' -InputText 'at-c5' -Value 'at-c5' -Display 'at-c5'
        Assert-HemoCellKind -WorkbookPath $workbook -Addr 'B2' -InputKind 'number' -ValueKind 'number'
        Assert-HemoCellKind -WorkbookPath $workbook -Addr 'C5' -InputKind 'text' -ValueKind 'text'

        $b2Cells = Read-HemoRange -FilePath $workbook -Range 'B2'
        Assert-HemoTrue -Condition ([string]$b2Cells['B2'].style.num_fmt -ceq 'currency') -Message ("B2 num_fmt expected currency but was '" + [string]$b2Cells['B2'].style.num_fmt + "'")
        Assert-HemoTrue -Condition ([bool]$b2Cells['B2'].style.bold) -Message 'B2 bold expected true'
    } finally {
        if ($null -ne $session) {
            Stop-HemoSession -Session $session
        }
    }
}

function Invoke-TestKeyboardMenuBar {
    $session = $null
    $seed = @'
hemo 1
sheet "Menus"

A1: text "a1"
B1: text "b1"
C1: text "c1"
'@
    $workspace = New-HemoTestWorkspace -Name '04-menus' -SeedContent ($seed + "`n")
    $workbook = $workspace.FilePath
    $capture = ($env:HEMO_WINAPP_CAPTURE -eq '1')

    try {
        $session = Start-HemoSession -FilePath $workbook

        # Open File with F10, navigate items and sections, then toggle View -> Gridlines.
        Send-HemoKeys -Session $session -Keys 'f10'
        if ($capture) {
            [void](Save-HemoScreenshot -Session $session -Name 'menu-file-open')
        }
        Send-HemoKeys -Session $session -Keys 'down'
        Send-HemoKeys -Session $session -Keys 'up'
        Send-HemoKeys -Session $session -Keys 'j'
        Send-HemoKeys -Session $session -Keys 'k'
        Send-HemoKeys -Session $session -Keys 'right'
        Send-HemoKeys -Session $session -Keys 'h'
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'right'
        Send-HemoKeys -Session $session -Keys 'down'
        Send-HemoKeys -Session $session -Keys 'up'
        Send-HemoKeys -Session $session -Keys 'j'
        Send-HemoKeys -Session $session -Keys 'k'
        if ($capture) {
            [void](Save-HemoScreenshot -Session $session -Name 'menu-view-gridlines')
        }
        Send-HemoKeys -Session $session -Keys 'enter'

        # Ctrl+v opens the same View menu; navigate and close without running an item.
        Send-HemoKeys -Session $session -Keys 'ctrl+v'
        Send-HemoKeys -Session $session -Keys 'down'
        Send-HemoKeys -Session $session -Keys 'j'
        Send-HemoKeys -Session $session -Keys 'k'
        Send-HemoKeys -Session $session -Keys 'up'
        Send-HemoKeys -Session $session -Keys 'escape'

        Assert-HemoFileCanonical -WorkbookPath $workbook -ExpectedText ($seed + "`n")
        Assert-HemoCheckOk -WorkbookPath $workbook

        # Esc must close the Edit menu without cancelling the Visual selection.
        Send-HemoKeys -Session $session -Keys 'v'
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'ctrl+e'
        if ($capture) {
            [void](Save-HemoScreenshot -Session $session -Name 'menu-edit-over-visual')
        }
        Send-HemoKeys -Session $session -Keys 'escape'
        Send-HemoKeys -Session $session -Keys 'd'

        Send-HemoCommand -Session $session -Command 'w'
        Wait-HemoFileText -WorkbookPath $workbook -ExpectedText 'C1: text "c1"' -ForbiddenText 'A1: text "a1"'

        $cleared = @'
hemo 1
sheet "Menus"

C1: text "c1"
'@
        Assert-HemoFileCanonical -WorkbookPath $workbook -ExpectedText ($cleared + "`n")
        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoRangeCellCount -WorkbookPath $workbook -Range 'A1:C1' -ExpectedCount 1
        Assert-HemoCellAbsent -WorkbookPath $workbook -Addr 'A1'
        Assert-HemoCellAbsent -WorkbookPath $workbook -Addr 'B1'
        Assert-HemoCell -FilePath $workbook -Addr 'C1' -InputText 'c1' -Value 'c1' -Display 'c1'

        # File -> Open prefills the command bar with "e " and can be cancelled with Esc.
        Send-HemoKeys -Session $session -Keys 'ctrl+f'
        Send-HemoKeys -Session $session -Keys 'enter'
        [void](Wait-HemoUiTree -Session $session -Pattern 'value="e "')
        Send-HemoKeys -Session $session -Keys 'escape'
        [void](Wait-HemoUiTree -Session $session -Pattern 'Edit ":"' -Absent)
        Assert-HemoFileCanonical -WorkbookPath $workbook -ExpectedText ($cleared + "`n")
    } finally {
        if ($null -ne $session) {
            Stop-HemoSession -Session $session
        }
    }
}

function Invoke-TestSearchModeNavigation {
    $session = $null
    $seed = @'
hemo 1
sheet "Search"

C1: text "beta"
A2: text "alpha"
B5: text "alpha"
'@
    $workspace = New-HemoTestWorkspace -Name '04-search' -SeedContent ($seed + "`n")
    $workbook = $workspace.FilePath

    try {
        $session = Start-HemoSession -FilePath $workbook

        Send-HemoKeys -Session $session -Keys '/'
        Send-HemoText -Session $session -Text 'alpha'
        Send-HemoKeys -Session $session -Keys 'enter'

        # Enter jumps to the first match A2; clearing it proves the landing address.
        Send-HemoKeys -Session $session -Keys 'd'
        Send-HemoCommand -Session $session -Command 'w'
        Wait-HemoFileText -WorkbookPath $workbook -ExpectedText 'C1: text "beta"' -ForbiddenText 'A2: text "alpha"'

        $afterClear = @'
hemo 1
sheet "Search"

C1: text "beta"
B5: text "alpha"
'@
        Assert-HemoFileCanonical -WorkbookPath $workbook -ExpectedText ($afterClear + "`n")
        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoCellAbsent -WorkbookPath $workbook -Addr 'A2'
        Assert-HemoCell -FilePath $workbook -Addr 'C1' -InputText 'beta' -Value 'beta' -Display 'beta'
        Assert-HemoCell -FilePath $workbook -Addr 'B5' -InputText 'alpha' -Value 'alpha' -Display 'alpha'

        # Undo restores A2; n jumps to the second match B5, where the cell is replaced.
        Send-HemoKeys -Session $session -Keys 'u'
        Send-HemoKeys -Session $session -Keys 'n'
        Send-HemoKeys -Session $session -Keys 'i'
        for ($i = 0; $i -lt 5; $i++) {
            Send-HemoKeys -Session $session -Keys 'backspace'
        }
        Send-HemoText -Session $session -Text 'found'
        Send-HemoKeys -Session $session -Keys 'escape'

        Send-HemoCommand -Session $session -Command 'w'
        Wait-HemoFileText -WorkbookPath $workbook -ExpectedText 'B5: text "found"' -ForbiddenText 'B5: text "alpha"'

        $final = @'
hemo 1
sheet "Search"

C1: text "beta"
A2: text "alpha"
B5: text "found"
'@
        Assert-HemoFileCanonical -WorkbookPath $workbook -ExpectedText ($final + "`n")
        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoRangeCellCount -WorkbookPath $workbook -Range 'A1:C5' -ExpectedCount 3
        Assert-HemoCell -FilePath $workbook -Addr 'A2' -InputText 'alpha' -Value 'alpha' -Display 'alpha'
        Assert-HemoCell -FilePath $workbook -Addr 'B5' -InputText 'found' -Value 'found' -Display 'found'
        Assert-HemoCell -FilePath $workbook -Addr 'C1' -InputText 'beta' -Value 'beta' -Display 'beta'
    } finally {
        if ($null -ne $session) {
            Stop-HemoSession -Session $session
        }
    }
}

function Invoke-TestHelpOverlay {
    $session = $null
    $seed = @'
hemo 1
sheet "Help"

A1: text "before"
'@
    $workspace = New-HemoTestWorkspace -Name '04-help' -SeedContent ($seed + "`n")
    $workbook = $workspace.FilePath
    $capture = ($env:HEMO_WINAPP_CAPTURE -eq '1')

    try {
        $session = Start-HemoSession -FilePath $workbook

        Send-HemoKeys -Session $session -Keys '?'
        [void](Wait-HemoUiTree -Session $session -Pattern 'Filter key reference')
        [void](Wait-HemoUiTree -Session $session -Pattern 'Key reference')
        if ($capture) {
            [void](Save-HemoScreenshot -Session $session -Name 'help-open')
        }

        Send-HemoText -Session $session -Text 'grid'
        [void](Wait-HemoUiTree -Session $session -Pattern 'gridlines')
        $filteredTree = Get-HemoUiTree -Session $session
        Assert-HemoTrue -Condition (-not ($filteredTree -match 'Move active cell')) -Message ("help filter 'grid' did not filter unrelated entries: " + $filteredTree)
        if ($capture) {
            [void](Save-HemoScreenshot -Session $session -Name 'help-filter-grid')
        }

        Send-HemoKeys -Session $session -Keys 'backspace'
        [void](Wait-HemoUiTree -Session $session -Pattern 'gridlines')

        Send-HemoKeys -Session $session -Keys 'escape'
        [void](Wait-HemoUiTree -Session $session -Pattern 'Filter key reference' -Absent)

        Send-HemoKeys -Session $session -Keys 'i'
        for ($i = 0; $i -lt 6; $i++) {
            Send-HemoKeys -Session $session -Keys 'backspace'
        }
        Send-HemoText -Session $session -Text 'after-help'
        Send-HemoKeys -Session $session -Keys 'escape'

        Send-HemoCommand -Session $session -Command 'w'
        Wait-HemoFileText -WorkbookPath $workbook -ExpectedText 'A1: text "after-help"'

        $expected = @'
hemo 1
sheet "Help"

A1: text "after-help"
'@
        Assert-HemoFileCanonical -WorkbookPath $workbook -ExpectedText ($expected + "`n")
        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoCell -FilePath $workbook -Addr 'A1' -InputText 'after-help' -Value 'after-help' -Display 'after-help'
    } finally {
        if ($null -ne $session) {
            Stop-HemoSession -Session $session
        }
    }
}

function Invoke-TestExternalChangeSaveConflict {
    $session = $null
    $seed = @'
hemo 1
sheet "Conflict"

A2: text "keep"
'@
    $workspace = New-HemoTestWorkspace -Name '04-conflict' -SeedContent ($seed + "`n")
    $workbook = $workspace.FilePath

    try {
        $session = Start-HemoSession -FilePath $workbook

        # Make an unsaved UI edit to A1.
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'ui-save'
        Send-HemoKeys -Session $session -Keys 'escape'

        # Another writer changes the file on disk.
        $mutate = Invoke-HemoCli -Arguments @('mutate', $workbook, '--cmd', 'set A1 external')
        Assert-HemoTrue -Condition ($mutate.ExitCode -eq 0 -and $null -ne $mutate.Json -and $mutate.Json.ok -eq $true) -Message ("external hemo mutate failed (exit " + $mutate.ExitCode + "): " + $mutate.Stdout.Trim() + " " + $mutate.Stderr.Trim())

        $external = @'
hemo 1
sheet "Conflict"

A1: text "external"
A2: text "keep"
'@
        Assert-HemoFileCanonical -WorkbookPath $workbook -ExpectedText ($external + "`n")
        Assert-HemoCheckOk -WorkbookPath $workbook

        # A normal :w refuses the revision conflict and must not overwrite external content.
        Send-HemoCommand -Session $session -Command 'w'
        Start-Sleep -Milliseconds 500
        Assert-HemoFileCanonical -WorkbookPath $workbook -ExpectedText ($external + "`n")

        # :w! forces the UI buffer over the external revision.
        Send-HemoCommand -Session $session -Command 'w!'
        Wait-HemoFileText -WorkbookPath $workbook -ExpectedText 'A1: text "ui-save"' -ForbiddenText 'A1: text "external"'

        $forced = @'
hemo 1
sheet "Conflict"

A1: text "ui-save"
A2: text "keep"
'@
        Assert-HemoFileCanonical -WorkbookPath $workbook -ExpectedText ($forced + "`n")
        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoCell -FilePath $workbook -Addr 'A1' -InputText 'ui-save' -Value 'ui-save' -Display 'ui-save'
        Assert-HemoCell -FilePath $workbook -Addr 'A2' -InputText 'keep' -Value 'keep' -Display 'keep'
    } finally {
        if ($null -ne $session) {
            Stop-HemoSession -Session $session
        }
    }
}

function Invoke-TestExternalChangeReload {
    $session = $null
    $seed = @'
hemo 1
sheet "Reload"

A1: text "seed"
B1: text "keep"
'@
    $workspace = New-HemoTestWorkspace -Name '04-reload' -SeedContent ($seed + "`n")
    $workbook = $workspace.FilePath

    try {
        $session = Start-HemoSession -FilePath $workbook

        # Unsaved UI edit on A1 that :e! must discard in favour of disk content.
        Send-HemoKeys -Session $session -Keys 'i'
        for ($i = 0; $i -lt 4; $i++) {
            Send-HemoKeys -Session $session -Keys 'backspace'
        }
        Send-HemoText -Session $session -Text 'discard-me'
        Send-HemoKeys -Session $session -Keys 'escape'

        $mutate = Invoke-HemoCli -Arguments @('mutate', $workbook, '--cmd', 'set A1 external-reload', '--cmd', 'set C3 75')
        Assert-HemoTrue -Condition ($mutate.ExitCode -eq 0 -and $null -ne $mutate.Json -and $mutate.Json.ok -eq $true) -Message ("external hemo mutate failed (exit " + $mutate.ExitCode + "): " + $mutate.Stdout.Trim() + " " + $mutate.Stderr.Trim())

        $external = @'
hemo 1
sheet "Reload"

A1: text "external-reload"
B1: text "keep"
C3: number 75
'@
        Assert-HemoFileCanonical -WorkbookPath $workbook -ExpectedText ($external + "`n")
        Assert-HemoCheckOk -WorkbookPath $workbook

        Send-HemoCommand -Session $session -Command 'e!'
        Start-Sleep -Milliseconds 300
        Assert-HemoFileCanonical -WorkbookPath $workbook -ExpectedText ($external + "`n")

        # After :e! the reloaded active cell is A1; move to B1, edit, and save.
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'i'
        for ($i = 0; $i -lt 4; $i++) {
            Send-HemoKeys -Session $session -Keys 'backspace'
        }
        Send-HemoText -Session $session -Text 'ui-b'
        Send-HemoKeys -Session $session -Keys 'escape'

        Send-HemoCommand -Session $session -Command 'w'
        Wait-HemoFileText -WorkbookPath $workbook -ExpectedText 'B1: text "ui-b"' -ForbiddenText 'B1: text "keep"'

        $final = @'
hemo 1
sheet "Reload"

A1: text "external-reload"
B1: text "ui-b"
C3: number 75
'@
        Assert-HemoFileCanonical -WorkbookPath $workbook -ExpectedText ($final + "`n")
        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoRangeCellCount -WorkbookPath $workbook -Range 'A1:C3' -ExpectedCount 3
        Assert-HemoCell -FilePath $workbook -Addr 'A1' -InputText 'external-reload' -Value 'external-reload' -Display 'external-reload'
        Assert-HemoCell -FilePath $workbook -Addr 'B1' -InputText 'ui-b' -Value 'ui-b' -Display 'ui-b'
        Assert-HemoCell -FilePath $workbook -Addr 'C3' -InputText '75' -Value 75 -Display '75'
        Assert-HemoCellKind -WorkbookPath $workbook -Addr 'C3' -InputKind 'number' -ValueKind 'number'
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
    @{ Name = 'CommandBarAndCompletion'; Run = { Invoke-TestCommandBarAndCompletion } },
    @{ Name = 'KeyboardMenuBar'; Run = { Invoke-TestKeyboardMenuBar } },
    @{ Name = 'SearchModeNavigation'; Run = { Invoke-TestSearchModeNavigation } },
    @{ Name = 'HelpOverlay'; Run = { Invoke-TestHelpOverlay } },
    @{ Name = 'ExternalChangeSaveConflict'; Run = { Invoke-TestExternalChangeSaveConflict } },
    @{ Name = 'ExternalChangeReload'; Run = { Invoke-TestExternalChangeReload } }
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

Write-Host ("Commands/menus/overlays summary: " + $passed + " passed, " + $failed + " failed, " + $cases.Count + " total")
if ($failed -gt 0) {
    foreach ($f in $failures) {
        Write-Host ("  - " + $f) -ForegroundColor Red
    }
    exit 1
}
exit 0
