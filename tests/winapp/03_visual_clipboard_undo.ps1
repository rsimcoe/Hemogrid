$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'HemogridWinApp.psm1') -Force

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

function Assert-HemoCellNumFmt {
    param(
        [Parameter(Mandatory = $true)][string]$WorkbookPath,
        [Parameter(Mandatory = $true)][string]$Addr,
        [Parameter(Mandatory = $true)][string]$ExpectedNumFmt
    )

    $cells = Read-HemoRange -FilePath $WorkbookPath -Range $Addr
    $key = $Addr.ToUpperInvariant()
    Assert-HemoTrue -Condition ($cells.ContainsKey($key)) -Message ("cell $Addr is absent from '$WorkbookPath'")
    $actualNumFmt = [string]$cells[$key].style.num_fmt
    Assert-HemoTrue -Condition ($actualNumFmt -ceq $ExpectedNumFmt) -Message ("cell $Addr num_fmt expected '$ExpectedNumFmt' but was '$actualNumFmt'")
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

function Invoke-TestVisualCopyPasteTopLeft {
    $session = $null
    $seed = @'
hemo 1
sheet "Clipboard"

A1: number 10
B1: number 20
A2: number 30
B2: number 40
'@
    $workspace = New-HemoTestWorkspace -Name '03-visual-copy-paste' -SeedContent $seed
    $workbook = $workspace.FilePath

    try {
        $session = Start-HemoSession -FilePath $workbook

        # Select A1:B2 in Visual mode and copy.
        Send-HemoKeys -Session $session -Keys 'v'
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'j'
        Send-HemoKeys -Session $session -Keys 'y'

        # Move from B2 to D3 and paste with top-left anchoring.
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'j'
        Send-HemoKeys -Session $session -Keys 'p'

        Send-HemoSaveAndWait -Session $session -WorkbookPath $workbook -ExpectedText 'D3: number 10'

        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoRangeCellCount -WorkbookPath $workbook -Range 'A1:E5' -ExpectedCount 8

        Assert-HemoCell -FilePath $workbook -Addr 'A1' -InputText '10' -Value 10 -Display '10'
        Assert-HemoCell -FilePath $workbook -Addr 'B1' -InputText '20' -Value 20 -Display '20'
        Assert-HemoCell -FilePath $workbook -Addr 'A2' -InputText '30' -Value 30 -Display '30'
        Assert-HemoCell -FilePath $workbook -Addr 'B2' -InputText '40' -Value 40 -Display '40'

        Assert-HemoCell -FilePath $workbook -Addr 'D3' -InputText '10' -Value 10 -Display '10'
        Assert-HemoCell -FilePath $workbook -Addr 'E3' -InputText '20' -Value 20 -Display '20'
        Assert-HemoCell -FilePath $workbook -Addr 'D4' -InputText '30' -Value 30 -Display '30'
        Assert-HemoCell -FilePath $workbook -Addr 'E4' -InputText '40' -Value 40 -Display '40'
    } finally {
        if ($null -ne $session) {
            Stop-HemoSession -Session $session
        }
    }
}

function Invoke-TestFormulaReferenceTranslation {
    $session = $null
    $seed = @'
hemo 1
sheet "Formulas"

A1: number 1
A2: number 2
A3: number 3
B1: number 10
B2: number 20
B3: number 30
C1: formula "=A1+$B$1"
C2: formula "=A$1+$B2"
'@
    $workspace = New-HemoTestWorkspace -Name '03-formula-translation' -SeedContent $seed
    $workbook = $workspace.FilePath

    try {
        $session = Start-HemoSession -FilePath $workbook

        # Move to C1, select C1:C2 in Visual mode, and copy.
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'v'
        Send-HemoKeys -Session $session -Keys 'j'
        Send-HemoKeys -Session $session -Keys 'y'

        # C2 -> D2, then paste with top-left at D2.
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'p'

        Send-HemoSaveAndWait -Session $session -WorkbookPath $workbook -ExpectedText 'D3: formula "=B$1+$B3"'

        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoRangeCellCount -WorkbookPath $workbook -Range 'A1:D3' -ExpectedCount 10

        Assert-HemoCell -FilePath $workbook -Addr 'C1' -InputText '=A1+$B$1' -Value 11 -Display '11'
        Assert-HemoCell -FilePath $workbook -Addr 'C2' -InputText '=A$1+$B2' -Value 21 -Display '21'
        Assert-HemoCell -FilePath $workbook -Addr 'D2' -InputText '=B2+$B$1' -Value 30 -Display '30'
        Assert-HemoCell -FilePath $workbook -Addr 'D3' -InputText '=B$1+$B3' -Value 40 -Display '40'

        Assert-HemoCellKind -WorkbookPath $workbook -Addr 'D2' -InputKind 'formula' -ValueKind 'number'
        Assert-HemoCellKind -WorkbookPath $workbook -Addr 'D3' -InputKind 'formula' -ValueKind 'number'
    } finally {
        if ($null -ne $session) {
            Stop-HemoSession -Session $session
        }
    }
}

function Invoke-TestVisualClearContents {
    $session = $null
    $seed = @'
hemo 1
sheet "Clear"

A1: text "vA1"
B1: text "vB1"
C1: text "vC1"
A2: text "vA2"
B2: text "vB2"
C2: text "vC2"
'@
    $workspace = New-HemoTestWorkspace -Name '03-visual-clear' -SeedContent $seed
    $workbook = $workspace.FilePath

    try {
        $session = Start-HemoSession -FilePath $workbook

        # Select A1:B1 in Visual mode and clear contents.
        Send-HemoKeys -Session $session -Keys 'v'
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'd'

        Send-HemoSaveAndWait -Session $session -WorkbookPath $workbook -ExpectedText 'C1: text "vC1"' -ForbiddenText 'A1: text "vA1"'

        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoRangeCellCount -WorkbookPath $workbook -Range 'A1:C2' -ExpectedCount 4

        Assert-HemoCellAbsent -WorkbookPath $workbook -Addr 'A1'
        Assert-HemoCellAbsent -WorkbookPath $workbook -Addr 'B1'
        Assert-HemoCell -FilePath $workbook -Addr 'C1' -InputText 'vC1' -Value 'vC1' -Display 'vC1'
        Assert-HemoCell -FilePath $workbook -Addr 'A2' -InputText 'vA2' -Value 'vA2' -Display 'vA2'
        Assert-HemoCell -FilePath $workbook -Addr 'B2' -InputText 'vB2' -Value 'vB2' -Display 'vB2'
        Assert-HemoCell -FilePath $workbook -Addr 'C2' -InputText 'vC2' -Value 'vC2' -Display 'vC2'
    } finally {
        if ($null -ne $session) {
            Stop-HemoSession -Session $session
        }
    }
}

function Invoke-TestVisualClearUndoRedo {
    $session = $null
    $seed = @'
hemo 1
sheet "Undo"

A1: number 1
B1: number 2
A2: number 3
B2: number 4
C1: number 99
'@
    $workspace = New-HemoTestWorkspace -Name '03-undo-redo' -SeedContent $seed
    $workbook = $workspace.FilePath

    try {
        $session = Start-HemoSession -FilePath $workbook

        # Select A1:B2 in Visual mode and clear all four cells in one transaction.
        Send-HemoKeys -Session $session -Keys 'v'
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'j'
        Send-HemoKeys -Session $session -Keys 'd'

        Send-HemoSaveAndWait -Session $session -WorkbookPath $workbook -ExpectedText 'C1: number 99' -ForbiddenText 'A1: number 1'

        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoRangeCellCount -WorkbookPath $workbook -Range 'A1:C2' -ExpectedCount 1
        Assert-HemoCellAbsent -WorkbookPath $workbook -Addr 'A1'
        Assert-HemoCellAbsent -WorkbookPath $workbook -Addr 'B1'
        Assert-HemoCellAbsent -WorkbookPath $workbook -Addr 'A2'
        Assert-HemoCellAbsent -WorkbookPath $workbook -Addr 'B2'
        Assert-HemoCell -FilePath $workbook -Addr 'C1' -InputText '99' -Value 99 -Display '99'

        # Single undo restores the full multi-cell clear.
        Send-HemoKeys -Session $session -Keys 'u'

        Send-HemoSaveAndWait -Session $session -WorkbookPath $workbook -ExpectedText 'A1: number 1'

        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoRangeCellCount -WorkbookPath $workbook -Range 'A1:C2' -ExpectedCount 5
        Assert-HemoCell -FilePath $workbook -Addr 'A1' -InputText '1' -Value 1 -Display '1'
        Assert-HemoCell -FilePath $workbook -Addr 'B1' -InputText '2' -Value 2 -Display '2'
        Assert-HemoCell -FilePath $workbook -Addr 'A2' -InputText '3' -Value 3 -Display '3'
        Assert-HemoCell -FilePath $workbook -Addr 'B2' -InputText '4' -Value 4 -Display '4'
        Assert-HemoCell -FilePath $workbook -Addr 'C1' -InputText '99' -Value 99 -Display '99'

        # Ctrl+r reapplies the full multi-cell clear.
        Send-HemoKeys -Session $session -Keys 'ctrl+r'

        Send-HemoSaveAndWait -Session $session -WorkbookPath $workbook -ExpectedText 'C1: number 99' -ForbiddenText 'A1: number 1'

        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoRangeCellCount -WorkbookPath $workbook -Range 'A1:C2' -ExpectedCount 1
        Assert-HemoCellAbsent -WorkbookPath $workbook -Addr 'A1'
        Assert-HemoCellAbsent -WorkbookPath $workbook -Addr 'B1'
        Assert-HemoCellAbsent -WorkbookPath $workbook -Addr 'A2'
        Assert-HemoCellAbsent -WorkbookPath $workbook -Addr 'B2'
        Assert-HemoCell -FilePath $workbook -Addr 'C1' -InputText '99' -Value 99 -Display '99'
    } finally {
        if ($null -ne $session) {
            Stop-HemoSession -Session $session
        }
    }
}

function Invoke-TestVisualFormatCommand {
    $session = $null
    $seed = @'
hemo 1
sheet "Formats"

A1: text "Item"
B1: text "Amount"
A2: text "Rent"
B2: number 1200
A3: text "Food"
B3: number 350.5
'@
    $workspace = New-HemoTestWorkspace -Name '03-visual-format' -SeedContent $seed
    $workbook = $workspace.FilePath

    try {
        $session = Start-HemoSession -FilePath $workbook

        # Move to B2, select B2:B3 in Visual mode, then apply currency via :format.
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'j'
        Send-HemoKeys -Session $session -Keys 'v'
        Send-HemoKeys -Session $session -Keys 'j'
        Send-HemoKeys -Session $session -Keys ':'
        Send-HemoText -Session $session -Text 'format currency'
        Send-HemoKeys -Session $session -Keys 'enter'

        Send-HemoSaveAndWait -Session $session -WorkbookPath $workbook -ExpectedText 'format B3 currency'

        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoRangeCellCount -WorkbookPath $workbook -Range 'A1:B3' -ExpectedCount 6

        Assert-HemoCell -FilePath $workbook -Addr 'B1' -InputText 'Amount' -Value 'Amount' -Display 'Amount'
        Assert-HemoCell -FilePath $workbook -Addr 'B2' -InputText '1200' -Value 1200 -Display '$1200.00'
        Assert-HemoCell -FilePath $workbook -Addr 'B3' -InputText '350.5' -Value 350.5 -Display '$350.50'

        Assert-HemoCellNumFmt -WorkbookPath $workbook -Addr 'B1' -ExpectedNumFmt 'general'
        Assert-HemoCellNumFmt -WorkbookPath $workbook -Addr 'B2' -ExpectedNumFmt 'currency'
        Assert-HemoCellNumFmt -WorkbookPath $workbook -Addr 'B3' -ExpectedNumFmt 'currency'

        $raw = [System.IO.File]::ReadAllText($workbook)
        Assert-HemoTrue -Condition ($raw.Contains('format B2 currency')) -Message ("saved workbook missing 'format B2 currency': " + $raw)
        Assert-HemoTrue -Condition ($raw.Contains('format B3 currency')) -Message ("saved workbook missing 'format B3 currency': " + $raw)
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
    @{ Name = 'VisualCopyPasteTopLeft'; Run = { Invoke-TestVisualCopyPasteTopLeft } },
    @{ Name = 'FormulaReferenceTranslation'; Run = { Invoke-TestFormulaReferenceTranslation } },
    @{ Name = 'VisualClearContents'; Run = { Invoke-TestVisualClearContents } },
    @{ Name = 'VisualClearUndoRedo'; Run = { Invoke-TestVisualClearUndoRedo } },
    @{ Name = 'VisualFormatCommand'; Run = { Invoke-TestVisualFormatCommand } }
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

Write-Host ("Visual/clipboard/undo summary: " + $passed + " passed, " + $failed + " failed, " + $cases.Count + " total")
if ($failed -gt 0) {
    foreach ($f in $failures) {
        Write-Host ("  - " + $f) -ForegroundColor Red
    }
    exit 1
}
exit 0
