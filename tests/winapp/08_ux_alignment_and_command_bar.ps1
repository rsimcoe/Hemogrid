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

function Wait-HemoUiTree {
    param(
        [Parameter(Mandatory = $true)]$Session,
        [Parameter(Mandatory = $true)][string]$Pattern,
        [int]$TimeoutMs = 4000
    )

    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
    $tree = ''
    while ([DateTime]::UtcNow -lt $deadline) {
        $tree = Get-HemoUiTree -Session $Session
        if ($tree -match $Pattern) { return $tree }
        Start-Sleep -Milliseconds 100
    }
    throw "Timed out waiting for UI tree pattern '$Pattern'. Last tree: $tree"
}

function Assert-HemoCheckOk {
    param([Parameter(Mandatory = $true)][string]$WorkbookPath)

    $check = Invoke-HemoCli -Arguments @('check', $WorkbookPath)
    Assert-HemoTrue -Condition ($check.ExitCode -eq 0) -Message ("hemo check failed (exit " + $check.ExitCode + "): " + $check.Stdout.Trim() + " " + $check.Stderr.Trim())
    Assert-HemoTrue -Condition (($null -ne $check.Json) -and ($check.Json.ok -eq $true)) -Message ("hemo check did not report ok: " + $check.Stdout.Trim())
}

function Invoke-TestUxAlignmentAndCommandBar {
    $session = $null
    $seed = @'
hemo 1
sheet "Sheet1"
'@
    $workspace = New-HemoTestWorkspace -Name '08-ux-alignment' -SeedContent ($seed + "`n")
    $workbook = $workspace.FilePath
    $capture = ($env:HEMO_WINAPP_CAPTURE -eq '1')

    try {
        $session = Start-HemoSession -FilePath $workbook

        # A1 = 10, A2 = 25, A3 = =SUM(A1:A2), B3 = =CONCAT("Hi ", "There").
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text '10'
        Send-HemoKeys -Session $session -Keys 'escape'
        Send-HemoKeys -Session $session -Keys 'j'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text '25'
        Send-HemoKeys -Session $session -Keys 'escape'
        Send-HemoKeys -Session $session -Keys 'j'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text '=SUM(A1:A2)'
        Send-HemoKeys -Session $session -Keys 'escape'
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text '=CONCAT("Hi ", "There")'
        Send-HemoKeys -Session $session -Keys 'escape'

        # File -> Save As (Ctrl+F, Down, Down, Enter) fills the inline command bar
        # with "w " and the right-aligned "Ctrl+B: Browse" hint.
        Send-HemoKeys -Session $session -Keys 'ctrl+f'
        Send-HemoKeys -Session $session -Keys 'down'
        Send-HemoKeys -Session $session -Keys 'down'
        Send-HemoKeys -Session $session -Keys 'enter'
        [void](Wait-HemoUiTree -Session $session -Pattern 'value="w "')
        if ($capture) {
            [void](Save-HemoScreenshot -Session $session -Name '08-command-bar-save-as')
        }
        Send-HemoKeys -Session $session -Keys 'escape'

        # Create Summary sheet, save and quit.
        Send-HemoCommand -Session $session -Command 'sheet-new Summary'
        Send-HemoCommand -Session $session -Command 'w'
        Wait-HemoFileText -WorkbookPath $workbook -ExpectedText 'sheet "Summary"'
        Wait-HemoFileText -WorkbookPath $workbook -ExpectedText 'A3: formula "=SUM(A1:A2)"'
        Send-HemoCommand -Session $session -Command 'q'
        $exited = $session.Process.WaitForExit(3000)
        Assert-HemoTrue -Condition $exited -Message 'hemo.exe did not exit within 3000 ms after :q enter.'

        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoCell -FilePath $workbook -Sheet 'Sheet1' -Addr 'A3' -InputText '=SUM(A1:A2)' -Value 35 -Display '35'
        Assert-HemoCell -FilePath $workbook -Sheet 'Sheet1' -Addr 'B3' -InputText '=CONCAT("Hi ", "There")' -Value 'Hi There' -Display 'Hi There'
        $check = Invoke-HemoCli -Arguments @('check', $workbook)
        $sheetNames = @($check.Json.data.sheet_names)
        Assert-HemoTrue -Condition (($sheetNames -join ',') -ceq 'Sheet1,Summary') -Message ("sheet_names expected Sheet1,Summary but was '" + ($sheetNames -join ',') + "'")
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
    @{ Name = 'ux_alignment_and_command_bar'; Run = { Invoke-TestUxAlignmentAndCommandBar } }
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

Write-Host ("UX alignment and command bar summary: " + $passed + " passed, " + $failed + " failed, " + $cases.Count + " total")
if ($failed -gt 0) {
    foreach ($f in $failures) {
        Write-Host ("  - " + $f) -ForegroundColor Red
    }
    exit 1
}
exit 0
