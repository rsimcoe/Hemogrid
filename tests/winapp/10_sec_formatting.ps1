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
                # The atomic replace may briefly race a read; retry until deadline.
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

function Invoke-TestSecIncomeStatementFormatting {
    $session = $null
    $capture = ($env:HEMO_WINAPP_CAPTURE -eq '1')
    $seed = @'
hemo 1
sheet "IncomeStatement"

A1: text "ACME CORPORATION"
A2: text "Consolidated Statements of Operations"
A3: text "(in thousands, except per share data)"
A5: text "Year Ended December 31,"
B5: formula "=DATE(2024,12,31)"
C5: formula "=DATE(2025,12,31)"
D5: formula "=DATE(2026,12,31)"
A6: text "Revenue"
B6: number 125000
C6: number 150000
D6: number 175000
A7: text "Cost of Revenue"
B7: number -50000
C7: number -60000
D7: number -70000
A8: text "Gross Profit"
B8: formula "=B6+B7"
C8: formula "=C6+C7"
D8: formula "=D6+D7"
A9: text "Gross Margin %"
B9: formula "=DIV(B8,B6)"
C9: formula "=DIV(C8,C6)"
D9: formula "=DIV(D8,D6)"
A10: text "Operating Expenses"
A11: text "Research & Development"
B11: number -12500
C11: number -14000
D11: number -16000
A12: text "Sales & Marketing"
B12: number -10000
C12: number -11000
D12: number -12000
A13: text "General & Administrative"
B13: number -12500
C13: number -12500
D13: number -14000
A14: text "Total Operating Expenses"
B14: formula "=SUM(B11:B13)"
C14: formula "=SUM(C11:C13)"
D14: formula "=SUM(D11:D13)"
A15: text "Net Income"
B15: formula "=B8+B14"
C15: formula "=C8+C14"
D15: formula "=D8+D14"
format A1 bold
format A2 bold
format A2:D2 align:center-across
format A3 italic
format A3:D3 align:center-across
format B5:D5 bold
format B5:D5 border:bottom
format B5:D5 date:my
format B6:D6 accounting:0
format B6:D7 fg:#0000FF
format B7:D8 comma:0
format B8:D8 bold
format B8:D8 border:subtotal
format B9:D9 percent:1
format B9:D9 italic
format A11:A13 indent:1
format B11:D13 fg:#0000FF
format B14:D14 comma:0
format B15:D15 accounting:0
width A 30
width B 14
width C 14
width D 14
'@
    $workspace = New-HemoTestWorkspace -Name '10-sec-formatting' -SeedContent $seed
    $workbook = $workspace.FilePath

    try {
        $session = Start-HemoSession -FilePath $workbook

        # Freeze rows 1-5 (title + period headers) and column A.
        Send-HemoCommand -Session $session -Command 'freeze B6'

        # Navigate down so the frozen headers stay pinned while the body scrolls.
        Send-HemoCommand -Session $session -Command 'goto A15'
        for ($i = 0; $i -lt 30; $i++) {
            Send-HemoKeys -Session $session -Keys 'j'
        }
        $scrolledTree = Get-HemoUiTree -Session $session
        Assert-HemoTrue -Condition (($scrolledTree.Trim().Length -gt 0) -and ($scrolledTree -match 'Hemogrid')) -Message ("window tree unavailable after scrolling with frozen panes. Tree: " + $scrolledTree)

        # Return to the statement body and apply SEC formatting through commands.
        Send-HemoCommand -Session $session -Command 'goto A6'
        Send-HemoCommand -Session $session -Command 'format B15 border:total'
        Send-HemoCommand -Session $session -Command 'format A1:D1 align:center-across'

        if ($capture) {
            [void](Save-HemoScreenshot -Session $session -Name '10-sec-income-statement')
        }

        Send-HemoSaveAndWait -Session $session -WorkbookPath $workbook -ExpectedText 'format B15 border:total' -ForbiddenText ''

        # Quit cleanly and verify the saved canonical workbook through the CLI.
        Send-HemoCommand -Session $session -Command 'q'
        $exited = $session.Process.WaitForExit(3000)
        Assert-HemoTrue -Condition $exited -Message 'hemo.exe did not exit within 3000 ms after :q enter.'
        $exitCode = $session.Process.ExitCode
        Assert-HemoTrue -Condition ($exitCode -eq 0) -Message ("hemo.exe exited with code " + $exitCode + " (expected 0).")

        Assert-HemoCheckOk -WorkbookPath $workbook

        $raw = [System.IO.File]::ReadAllText($workbook)
        Assert-HemoTrue -Condition $raw.Contains('format A1:D3 align:center-across') -Message ("saved workbook missing coalesced 'format A1:D3 align:center-across': " + $raw)
        Assert-HemoTrue -Condition $raw.Contains('format B15 border:total') -Message ("saved workbook missing 'format B15 border:total': " + $raw)
        Assert-HemoTrue -Condition $raw.Contains('format B15:D15 accounting:0') -Message ("saved workbook missing 'format B15:D15 accounting:0': " + $raw)
        Assert-HemoTrue -Condition $raw.Contains('format B5:D5 date:my') -Message ("saved workbook missing 'format B5:D5 date:my': " + $raw)
        Assert-HemoTrue -Condition $raw.Contains('format A11:A13 indent:1') -Message ("saved workbook missing 'format A11:A13 indent:1': " + $raw)
        Assert-HemoTrue -Condition (-not $raw.Contains("`r")) -Message 'canonical save should use LF line endings.'

        Assert-HemoCell -FilePath $workbook -Addr 'A1' -InputText 'ACME CORPORATION' -Value 'ACME CORPORATION' -Display 'ACME CORPORATION'
        Assert-HemoCell -FilePath $workbook -Addr 'D5' -InputText '=DATE(2026,12,31)' -Display 'Dec-26'
        Assert-HemoCell -FilePath $workbook -Addr 'B6' -InputText '125000' -Value 125000 -Display '$125,000'
        Assert-HemoCell -FilePath $workbook -Addr 'B9' -InputText '=DIV(B8,B6)' -Display '60.0%'
        Assert-HemoCell -FilePath $workbook -Addr 'B15' -InputText '=B8+B14' -Value 40000 -Display '$40,000'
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
    @{ Name = 'SecIncomeStatementFormatting'; Run = { Invoke-TestSecIncomeStatementFormatting } }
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

Write-Host ("SEC formatting summary: " + $passed + " passed, " + $failed + " failed, " + $cases.Count + " total")
if ($failed -gt 0) {
    foreach ($f in $failures) {
        Write-Host ("  - " + $f) -ForegroundColor Red
    }
    exit 1
}
exit 0
