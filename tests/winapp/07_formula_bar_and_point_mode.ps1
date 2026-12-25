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
        [Parameter(Mandatory = $true)][string]$ExpectedText,
        [int]$TimeoutMs = 5000
    )

    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
    while ([DateTime]::UtcNow -lt $deadline) {
        if (Test-Path -LiteralPath $WorkbookPath) {
            try {
                $text = [System.IO.File]::ReadAllText($WorkbookPath)
                if ($text.Contains($ExpectedText)) { return }
            } catch {
                # Atomic rename may briefly race a read; retry until deadline.
            }
        }
        Start-Sleep -Milliseconds 100
    }

    $current = ''
    if (Test-Path -LiteralPath $WorkbookPath) {
        $current = [System.IO.File]::ReadAllText($WorkbookPath)
    }
    throw "Timed out waiting for saved workbook '$WorkbookPath' to contain '$ExpectedText'. Current content: $current"
}

function New-FormulaWorkspace {
    param([string]$Name)

    $seed = @'
hemo 1
sheet "Formulas"

A1: number 10
A2: number 20
A3: number 30
B1: number 5
'@
    return New-HemoTestWorkspace -Name $Name -SeedContent ($seed + "`n")
}

function Assert-HemoCheckOk {
    param([Parameter(Mandatory = $true)][string]$WorkbookPath)

    $check = Invoke-HemoCli -Arguments @('check', $WorkbookPath)
    Assert-HemoTrue -Condition ($check.ExitCode -eq 0) -Message ("hemo check failed (exit " + $check.ExitCode + "): " + $check.Stdout.Trim() + " " + $check.Stderr.Trim())
    Assert-HemoTrue -Condition (($null -ne $check.Json) -and ($check.Json.ok -eq $true)) -Message ("hemo check did not report ok: " + $check.Stdout.Trim())
}

function Invoke-TestFormulaBarDisplayAndEdit {
    $session = $null
    $workspace = New-FormulaWorkspace -Name '07-formula-bar'
    $workbook = $workspace.FilePath
    $capture = ($env:HEMO_WINAPP_CAPTURE -eq '1')

    try {
        $session = Start-HemoSession -FilePath $workbook

        $tree = Get-HemoUiTree -Session $session
        Assert-HemoTrue -Condition (($tree.Trim().Length -gt 0) -and ($tree -match 'Hemogrid')) -Message ("winapp ui inspect did not return a Hemogrid window tree. Output: " + $tree)

        # Move to B2, enter a formula via the top formula bar field, commit with Esc.
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'j'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text '=A1*2'
        Send-HemoKeys -Session $session -Keys 'escape'

        if ($capture) {
            [void](Save-HemoScreenshot -Session $session -Name '07-formula-bar-normal')
        }

        Send-HemoCommand -Session $session -Command 'w'
        Wait-HemoFileText -WorkbookPath $workbook -ExpectedText 'B2: formula "=A1*2"'

        Assert-HemoCell -FilePath $workbook -Addr 'B2' -InputText '=A1*2' -Value 20 -Display '20'
        Assert-HemoCheckOk -WorkbookPath $workbook
    } finally {
        if ($null -ne $session) {
            Stop-HemoSession -Session $session
        }
    }
}

function Invoke-TestPointModeSingleCellAndOperators {
    $session = $null
    $workspace = New-FormulaWorkspace -Name '07-point-single'
    $workbook = $workspace.FilePath

    try {
        $session = Start-HemoSession -FilePath $workbook

        # C1: = picks B1, '+' accepts it and resumes entry, two Lefts pick A1.
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text '='
        Send-HemoKeys -Session $session -Keys 'left'
        Send-HemoText -Session $session -Text '+'
        Send-HemoKeys -Session $session -Keys 'left'
        Send-HemoKeys -Session $session -Keys 'left'
        Send-HemoKeys -Session $session -Keys 'enter'

        Send-HemoCommand -Session $session -Command 'w'
        Wait-HemoFileText -WorkbookPath $workbook -ExpectedText 'C1: formula "=B1+A1"'

        Assert-HemoCell -FilePath $workbook -Addr 'C1' -InputText '=B1+A1' -Value 15 -Display '15'
        Assert-HemoCheckOk -WorkbookPath $workbook
    } finally {
        if ($null -ne $session) {
            Stop-HemoSession -Session $session
        }
    }
}

function Invoke-TestPointModeRangeAndF4Absolute {
    $session = $null
    $workspace = New-FormulaWorkspace -Name '07-point-range'
    $workbook = $workspace.FilePath
    $capture = ($env:HEMO_WINAPP_CAPTURE -eq '1')

    try {
        $session = Start-HemoSession -FilePath $workbook

        # C2: =SUM(, Left Left Up -> A1, Shift+Down twice -> A1:A3, F4 -> $A$1:$A$3.
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'j'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text '=SUM('
        Send-HemoKeys -Session $session -Keys 'left'
        Send-HemoKeys -Session $session -Keys 'left'
        Send-HemoKeys -Session $session -Keys 'up'
        Send-HemoKeys -Session $session -Keys 'shift+down'
        Send-HemoKeys -Session $session -Keys 'shift+down'

        if ($capture) {
            [void](Save-HemoScreenshot -Session $session -Name '07-formula-point-range')
        }

        Send-HemoKeys -Session $session -Keys 'f4'
        Send-HemoText -Session $session -Text ')'
        Send-HemoKeys -Session $session -Keys 'enter'

        Send-HemoCommand -Session $session -Command 'w'
        Wait-HemoFileText -WorkbookPath $workbook -ExpectedText 'C2: formula "=SUM($A$1:$A$3)"'

        Assert-HemoCell -FilePath $workbook -Addr 'C2' -InputText '=SUM($A$1:$A$3)' -Value 60 -Display '60'
        Assert-HemoCheckOk -WorkbookPath $workbook
    } finally {
        if ($null -ne $session) {
            Stop-HemoSession -Session $session
        }
    }
}

function Invoke-TestPointModeCancelAndPlainText {
    $session = $null
    $workspace = New-FormulaWorkspace -Name '07-point-cancel'
    $workbook = $workspace.FilePath

    try {
        $session = Start-HemoSession -FilePath $workbook

        # C3: '=' plus Left enters Point mode; Ctrl+c cancels the entire edit.
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'j'
        Send-HemoKeys -Session $session -Keys 'j'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text '='
        Send-HemoKeys -Session $session -Keys 'left'
        Send-HemoKeys -Session $session -Keys 'ctrl+c'

        # D1: plain text editing is unaffected by formula point mode.
        Send-HemoKeys -Session $session -Keys 'k'
        Send-HemoKeys -Session $session -Keys 'k'
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'plain_label'
        Send-HemoKeys -Session $session -Keys 'escape'

        Send-HemoCommand -Session $session -Command 'w'
        Wait-HemoFileText -WorkbookPath $workbook -ExpectedText 'D1: text "plain_label"'

        $c3 = Read-HemoRange -FilePath $workbook -Range 'C3'
        Assert-HemoTrue -Condition ($c3.Count -eq 0) -Message ("expected C3 to remain empty after cancelled Point-mode edit but found " + $c3.Count + " cell(s)")
        Assert-HemoCell -FilePath $workbook -Addr 'D1' -InputText 'plain_label' -Value 'plain_label'
        Assert-HemoCheckOk -WorkbookPath $workbook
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
    @{ Name = 'formula_bar_display_and_edit'; Run = { Invoke-TestFormulaBarDisplayAndEdit } },
    @{ Name = 'point_mode_single_cell_and_operators'; Run = { Invoke-TestPointModeSingleCellAndOperators } },
    @{ Name = 'point_mode_range_and_f4_absolute'; Run = { Invoke-TestPointModeRangeAndF4Absolute } },
    @{ Name = 'point_mode_cancel_and_plain_text'; Run = { Invoke-TestPointModeCancelAndPlainText } }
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

Write-Host ("Formula bar and point mode summary: " + $passed + " passed, " + $failed + " failed, " + $cases.Count + " total")
if ($failed -gt 0) {
    foreach ($f in $failures) {
        Write-Host ("  - " + $f) -ForegroundColor Red
    }
    exit 1
}
exit 0
