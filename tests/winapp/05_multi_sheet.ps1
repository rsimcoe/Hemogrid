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
        [string]$ForbiddenText = '',
        [int]$TimeoutMs = 5000
    )

    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
    while ([DateTime]::UtcNow -lt $deadline) {
        if (Test-Path -LiteralPath $WorkbookPath) {
            try {
                $text = [System.IO.File]::ReadAllText($WorkbookPath)
                $hasExpected = $text.Contains($ExpectedText)
                $hasForbidden = ($ForbiddenText.Length -gt 0) -and $text.Contains($ForbiddenText)
                if ($hasExpected -and -not $hasForbidden) { return }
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

function Invoke-TestMultiSheetWorkflow {
    $session = $null
    $seed = @'
hemo 1
sheet "Sheet1"
'@
    $workspace = New-HemoTestWorkspace -Name '05-multi-sheet' -SeedContent ($seed + "`n")
    $workbook = $workspace.FilePath

    try {
        $session = Start-HemoSession -FilePath $workbook

        # Sheet1!A1 = 100, Sheet1!A2 = 250.
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text '100'
        Send-HemoKeys -Session $session -Keys 'escape'
        Send-HemoKeys -Session $session -Keys 'j'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text '250'
        Send-HemoKeys -Session $session -Keys 'escape'

        # Create Summary and enter a cross-sheet formula in Summary!A1.
        Send-HemoCommand -Session $session -Command 'sheet-new Summary'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text '=SUM(Sheet1!A1:A2)'
        Send-HemoKeys -Session $session -Keys 'escape'

        # gT switches back to Sheet1; prove it by editing Sheet1!A1 to 150.
        Send-HemoKeys -Session $session -Keys 'g'
        Send-HemoKeys -Session $session -Keys 'T'
        Send-HemoKeys -Session $session -Keys 'g'
        Send-HemoKeys -Session $session -Keys 'g'
        Send-HemoKeys -Session $session -Keys 'd'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text '150'
        Send-HemoKeys -Session $session -Keys 'escape'

        # gt switches to Summary; rename it to Totals, save and quit.
        Send-HemoKeys -Session $session -Keys 'g'
        Send-HemoKeys -Session $session -Keys 't'
        Send-HemoCommand -Session $session -Command 'sheet-rename Totals'
        Send-HemoCommand -Session $session -Command 'w'

        Wait-HemoFileText -WorkbookPath $workbook -ExpectedText 'sheet "Totals"' -ForbiddenText 'sheet "Summary"'
        Wait-HemoFileText -WorkbookPath $workbook -ExpectedText '=SUM(Sheet1!A1:A2)'

        Send-HemoCommand -Session $session -Command 'q'
        Start-Sleep -Milliseconds 200

        $check = Invoke-HemoCli -Arguments @('check', $workbook)
        Assert-HemoTrue -Condition ($check.ExitCode -eq 0) -Message ("hemo check failed (exit " + $check.ExitCode + "): " + $check.Stdout.Trim() + " " + $check.Stderr.Trim())
        Assert-HemoTrue -Condition (($null -ne $check.Json) -and ($check.Json.ok -eq $true)) -Message ("hemo check did not report ok: " + $check.Stdout.Trim())
        Assert-HemoTrue -Condition ([int]$check.Json.data.sheets -eq 2) -Message ("expected 2 sheets but check reported '" + [string]$check.Json.data.sheets + "'")
        $sheetNames = @($check.Json.data.sheet_names)
        Assert-HemoTrue -Condition (($sheetNames -join ',') -ceq 'Sheet1,Totals') -Message ("sheet_names expected Sheet1,Totals but was '" + ($sheetNames -join ',') + "'")

        Assert-HemoCell -FilePath $workbook -Sheet 'Sheet1' -Addr 'A1' -InputText '150' -Value 150 -Display '150'
        Assert-HemoCell -FilePath $workbook -Sheet 'Sheet1' -Addr 'A2' -InputText '250' -Value 250 -Display '250'
        Assert-HemoCell -FilePath $workbook -Sheet 'Totals' -Addr 'A1' -InputText '=SUM(Sheet1!A1:A2)' -Value 400 -Display '400'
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
    @{ Name = 'MultiSheetWorkflow'; Run = { Invoke-TestMultiSheetWorkflow } }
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

Write-Host ("Multi-sheet summary: " + $passed + " passed, " + $failed + " failed, " + $cases.Count + " total")
if ($failed -gt 0) {
    foreach ($f in $failures) {
        Write-Host ("  - " + $f) -ForegroundColor Red
    }
    exit 1
}
exit 0
