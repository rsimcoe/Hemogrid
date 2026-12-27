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

function Send-HemoSaveAndWait {
    param(
        [Parameter(Mandatory = $true)]$Session,
        [Parameter(Mandatory = $true)][string]$WorkbookPath,
        [string]$ExpectedText = '',
        [string]$ForbiddenText = '',
        [int]$TimeoutMs = 5000
    )

    Send-HemoKeys -Session $Session -Keys ':'
    Send-HemoKeys -Session $Session -Keys 'w'
    Send-HemoKeys -Session $Session -Keys 'enter'

    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
    while ([DateTime]::UtcNow -lt $deadline) {
        if (Test-Path -LiteralPath $WorkbookPath) {
            try {
                $text = [System.IO.File]::ReadAllText($WorkbookPath)
                $matchesExpected = ($ExpectedText.Length -eq 0) -or $text.Contains($ExpectedText)
                $matchesForbidden = ($ForbiddenText.Length -eq 0) -or (-not $text.Contains($ForbiddenText))
                if ($matchesExpected -and $matchesForbidden) { return }
            } catch {
                # The atomic rename may briefly race a read; retry until deadline.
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

function Assert-HemoCheckOk {
    param([Parameter(Mandatory = $true)][string]$WorkbookPath)

    $check = Invoke-HemoCli -Arguments @('check', $WorkbookPath)
    Assert-HemoTrue -Condition ($check.ExitCode -eq 0) -Message ("hemo check failed (exit " + $check.ExitCode + "): " + $check.Stdout.Trim() + " " + $check.Stderr.Trim())
    Assert-HemoTrue -Condition (($null -ne $check.Json) -and ($check.Json.ok -eq $true)) -Message ("hemo check did not report ok: " + $check.Stdout.Trim())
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

function Invoke-TestRowInsertAndDelete {
    $session = $null
    $seed = @'
hemo 1
sheet "Rows"

A1: number 10
A2: number 20
A3: number 30
A4: formula "=SUM(A1:A3)"
'@
    $workspace = New-HemoTestWorkspace -Name '09-row-insert-delete' -SeedContent $seed
    $workbook = $workspace.FilePath

    try {
        $session = Start-HemoSession -FilePath $workbook

        # Move A1 -> A2 and insert a row at the active row.
        Send-HemoKeys -Session $session -Keys 'j'
        Send-HemoCommand -Session $session -Command 'row-insert'
        Send-HemoSaveAndWait -Session $session -WorkbookPath $workbook -ExpectedText 'A5: formula "=SUM(A1:A4)"' -ForbiddenText 'A2: number'

        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoRangeCellCount -WorkbookPath $workbook -Range 'A1:A6' -ExpectedCount 4
        Assert-HemoCellAbsent -WorkbookPath $workbook -Addr 'A2'
        Assert-HemoCell -FilePath $workbook -Addr 'A1' -InputText '10' -Value 10 -Display '10'
        Assert-HemoCell -FilePath $workbook -Addr 'A3' -InputText '20' -Value 20 -Display '20'
        Assert-HemoCell -FilePath $workbook -Addr 'A4' -InputText '30' -Value 30 -Display '30'
        Assert-HemoCell -FilePath $workbook -Addr 'A5' -InputText '=SUM(A1:A4)' -Value 60 -Display '60'

        # Enter 5 into A2; the shifted total recalculates to 65.
        Send-HemoCommand -Session $session -Command 'goto A2'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text '5'
        Send-HemoKeys -Session $session -Keys 'escape'
        Send-HemoSaveAndWait -Session $session -WorkbookPath $workbook -ExpectedText 'A2: number 5'

        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoRangeCellCount -WorkbookPath $workbook -Range 'A1:A6' -ExpectedCount 5
        Assert-HemoCell -FilePath $workbook -Addr 'A1' -InputText '10' -Value 10 -Display '10'
        Assert-HemoCell -FilePath $workbook -Addr 'A2' -InputText '5' -Value 5 -Display '5'
        Assert-HemoCell -FilePath $workbook -Addr 'A3' -InputText '20' -Value 20 -Display '20'
        Assert-HemoCell -FilePath $workbook -Addr 'A4' -InputText '30' -Value 30 -Display '30'
        Assert-HemoCell -FilePath $workbook -Addr 'A5' -InputText '=SUM(A1:A4)' -Value 65 -Display '65'

        # Delete row 2; the formula shrinks to A1:A3 and evaluates to 60.
        Send-HemoCommand -Session $session -Command 'row-delete 2'
        Send-HemoSaveAndWait -Session $session -WorkbookPath $workbook -ExpectedText 'A4: formula "=SUM(A1:A3)"' -ForbiddenText 'A5:'

        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoRangeCellCount -WorkbookPath $workbook -Range 'A1:A6' -ExpectedCount 4
        Assert-HemoCell -FilePath $workbook -Addr 'A1' -InputText '10' -Value 10 -Display '10'
        Assert-HemoCell -FilePath $workbook -Addr 'A2' -InputText '20' -Value 20 -Display '20'
        Assert-HemoCell -FilePath $workbook -Addr 'A3' -InputText '30' -Value 30 -Display '30'
        Assert-HemoCell -FilePath $workbook -Addr 'A4' -InputText '=SUM(A1:A3)' -Value 60 -Display '60'
        Assert-HemoCellAbsent -WorkbookPath $workbook -Addr 'A5'

        # Undo restores the deleted row and the 65 total at A5.
        Send-HemoKeys -Session $session -Keys 'u'
        Send-HemoSaveAndWait -Session $session -WorkbookPath $workbook -ExpectedText 'A5: formula "=SUM(A1:A4)"' -ForbiddenText 'A4: formula'

        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoRangeCellCount -WorkbookPath $workbook -Range 'A1:A6' -ExpectedCount 5
        Assert-HemoCell -FilePath $workbook -Addr 'A1' -InputText '10' -Value 10 -Display '10'
        Assert-HemoCell -FilePath $workbook -Addr 'A2' -InputText '5' -Value 5 -Display '5'
        Assert-HemoCell -FilePath $workbook -Addr 'A3' -InputText '20' -Value 20 -Display '20'
        Assert-HemoCell -FilePath $workbook -Addr 'A4' -InputText '30' -Value 30 -Display '30'
        Assert-HemoCell -FilePath $workbook -Addr 'A5' -InputText '=SUM(A1:A4)' -Value 65 -Display '65'
    } finally {
        if ($null -ne $session) {
            Stop-HemoSession -Session $session
        }
    }
}

function Invoke-TestColInsertAndDelete {
    $session = $null
    $seed = @'
hemo 1
sheet "Cols"

A1: number 10
B1: number 20
C1: formula "=A1+B1"
'@
    $workspace = New-HemoTestWorkspace -Name '09-col-insert-delete' -SeedContent $seed
    $workbook = $workspace.FilePath

    try {
        $session = Start-HemoSession -FilePath $workbook

        # Insert a column before B; formulas shift to the right.
        Send-HemoCommand -Session $session -Command 'col-insert B'
        Send-HemoSaveAndWait -Session $session -WorkbookPath $workbook -ExpectedText 'D1: formula "=A1+C1"' -ForbiddenText 'B1:'

        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoRangeCellCount -WorkbookPath $workbook -Range 'A1:D1' -ExpectedCount 3
        Assert-HemoCellAbsent -WorkbookPath $workbook -Addr 'B1'
        Assert-HemoCell -FilePath $workbook -Addr 'A1' -InputText '10' -Value 10 -Display '10'
        Assert-HemoCell -FilePath $workbook -Addr 'C1' -InputText '20' -Value 20 -Display '20'
        Assert-HemoCell -FilePath $workbook -Addr 'D1' -InputText '=A1+C1' -Value 30 -Display '30'

        # Delete column B; values and formula shift back.
        Send-HemoCommand -Session $session -Command 'col-delete B'
        Send-HemoSaveAndWait -Session $session -WorkbookPath $workbook -ExpectedText 'C1: formula "=A1+B1"' -ForbiddenText 'D1:'

        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoRangeCellCount -WorkbookPath $workbook -Range 'A1:D1' -ExpectedCount 3
        Assert-HemoCellAbsent -WorkbookPath $workbook -Addr 'D1'
        Assert-HemoCell -FilePath $workbook -Addr 'A1' -InputText '10' -Value 10 -Display '10'
        Assert-HemoCell -FilePath $workbook -Addr 'B1' -InputText '20' -Value 20 -Display '20'
        Assert-HemoCell -FilePath $workbook -Addr 'C1' -InputText '=A1+B1' -Value 30 -Display '30'

        # Save and quit, then verify the persisted workbook through the CLI.
        Send-HemoCommand -Session $session -Command 'w'
        Send-HemoCommand -Session $session -Command 'q'

        $exited = $session.Process.WaitForExit(3000)
        Assert-HemoTrue -Condition $exited -Message 'hemo.exe did not exit within 3000 ms after :q enter.'
        $exitCode = $session.Process.ExitCode
        Assert-HemoTrue -Condition ($exitCode -eq 0) -Message ("hemo.exe exited with code " + $exitCode + " (expected 0).")

        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoRangeCellCount -WorkbookPath $workbook -Range 'A1:D1' -ExpectedCount 3
        Assert-HemoCellAbsent -WorkbookPath $workbook -Addr 'D1'
        Assert-HemoCell -FilePath $workbook -Addr 'A1' -InputText '10' -Value 10 -Display '10'
        Assert-HemoCell -FilePath $workbook -Addr 'B1' -InputText '20' -Value 20 -Display '20'
        Assert-HemoCell -FilePath $workbook -Addr 'C1' -InputText '=A1+B1' -Value 30 -Display '30'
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
    @{ Name = 'RowInsertAndDelete'; Run = { Invoke-TestRowInsertAndDelete } },
    @{ Name = 'ColInsertAndDelete'; Run = { Invoke-TestColInsertAndDelete } }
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

Write-Host ("Structural edits summary: " + $passed + " passed, " + $failed + " failed, " + $cases.Count + " total")
if ($failed -gt 0) {
    foreach ($f in $failures) {
        Write-Host ("  - " + $f) -ForegroundColor Red
    }
    exit 1
}
exit 0
