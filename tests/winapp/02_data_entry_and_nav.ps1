$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'HemogridWinApp.psm1') -Force

function Send-HemoSaveAndWait {
    param(
        [Parameter(Mandatory = $true)]$Session,
        [Parameter(Mandatory = $true)][string]$WorkbookPath,
        [Parameter(Mandatory = $true)][string]$ExpectedText,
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
                if ($text.Contains($ExpectedText)) { return }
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
    throw "Timed out waiting for saved workbook '$WorkbookPath' to contain '$ExpectedText'. Current content: $current"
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

function Invoke-TestLetterMotionsAndJumps {
    $session = $null
    $workspace = New-HemoTestWorkspace -Name '02-letter-motions' -SeedContent "hemo 1`nsheet `"Motions`"`n"
    $workbook = $workspace.FilePath

    try {
        $session = Start-HemoSession -FilePath $workbook

        # Initial active cell must be A1 in Normal mode.
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'start_A1'
        Send-HemoKeys -Session $session -Keys 'escape'

        # l -> B1, j -> B2, h -> A2, k -> A1.
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'move_l_B1'
        Send-HemoKeys -Session $session -Keys 'escape'

        Send-HemoKeys -Session $session -Keys 'j'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'move_j_B2'
        Send-HemoKeys -Session $session -Keys 'escape'

        Send-HemoKeys -Session $session -Keys 'h'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'move_h_A2'
        Send-HemoKeys -Session $session -Keys 'escape'

        Send-HemoKeys -Session $session -Keys 'k'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text '_k'
        Send-HemoKeys -Session $session -Keys 'escape'

        # Populate cells across rows and columns: last row is 4, last column is D.
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'j'
        Send-HemoKeys -Session $session -Keys 'j'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'pop_C3'
        Send-HemoKeys -Session $session -Keys 'escape'

        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'pop_D3'
        Send-HemoKeys -Session $session -Keys 'escape'

        Send-HemoKeys -Session $session -Keys 'j'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'pop_D4'
        Send-HemoKeys -Session $session -Keys 'escape'

        # gg returns to A1 from D4.
        Send-HemoKeys -Session $session -Keys 'g'
        Send-HemoKeys -Session $session -Keys 'g'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text '_gg'
        Send-HemoKeys -Session $session -Keys 'escape'

        # G moves to the last populated row (4) while keeping column B.
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'G'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'jump_G_B4'
        Send-HemoKeys -Session $session -Keys 'escape'

        # Home moves to column A on row 4.
        Send-HemoKeys -Session $session -Keys 'home'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'jump_Home_A4'
        Send-HemoKeys -Session $session -Keys 'escape'

        # End moves to the last populated column (D) on row 4.
        Send-HemoKeys -Session $session -Keys 'end'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text '_End'
        Send-HemoKeys -Session $session -Keys 'escape'

        Send-HemoSaveAndWait -Session $session -WorkbookPath $workbook -ExpectedText 'A1: text "start_A1_k_gg"'

        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoRangeCellCount -WorkbookPath $workbook -Range 'A1:D4' -ExpectedCount 9

        Assert-HemoCell -FilePath $workbook -Addr 'A1' -InputText 'start_A1_k_gg' -Value 'start_A1_k_gg' -Display 'start_A1_k_gg'
        Assert-HemoCell -FilePath $workbook -Addr 'B1' -InputText 'move_l_B1' -Value 'move_l_B1' -Display 'move_l_B1'
        Assert-HemoCell -FilePath $workbook -Addr 'B2' -InputText 'move_j_B2' -Value 'move_j_B2' -Display 'move_j_B2'
        Assert-HemoCell -FilePath $workbook -Addr 'A2' -InputText 'move_h_A2' -Value 'move_h_A2' -Display 'move_h_A2'
        Assert-HemoCell -FilePath $workbook -Addr 'C3' -InputText 'pop_C3' -Value 'pop_C3' -Display 'pop_C3'
        Assert-HemoCell -FilePath $workbook -Addr 'D3' -InputText 'pop_D3' -Value 'pop_D3' -Display 'pop_D3'
        Assert-HemoCell -FilePath $workbook -Addr 'B4' -InputText 'jump_G_B4' -Value 'jump_G_B4' -Display 'jump_G_B4'
        Assert-HemoCell -FilePath $workbook -Addr 'A4' -InputText 'jump_Home_A4' -Value 'jump_Home_A4' -Display 'jump_Home_A4'
        Assert-HemoCell -FilePath $workbook -Addr 'D4' -InputText 'pop_D4_End' -Value 'pop_D4_End' -Display 'pop_D4_End'
    } finally {
        if ($null -ne $session) {
            Stop-HemoSession -Session $session
        }
    }
}

function Invoke-TestArrowMotions {
    $session = $null
    $workspace = New-HemoTestWorkspace -Name '02-arrow-motions' -SeedContent "hemo 1`nsheet `"Arrows`"`n"
    $workbook = $workspace.FilePath

    try {
        $session = Start-HemoSession -FilePath $workbook

        # right -> B1
        Send-HemoKeys -Session $session -Keys 'right'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'arrow_right_B1'
        Send-HemoKeys -Session $session -Keys 'escape'

        # down -> B2
        Send-HemoKeys -Session $session -Keys 'down'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'arrow_down_B2'
        Send-HemoKeys -Session $session -Keys 'escape'

        # left -> A2
        Send-HemoKeys -Session $session -Keys 'left'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'arrow_left_A2'
        Send-HemoKeys -Session $session -Keys 'escape'

        # up -> A1
        Send-HemoKeys -Session $session -Keys 'up'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'arrow_up_A1'
        Send-HemoKeys -Session $session -Keys 'escape'

        Send-HemoSaveAndWait -Session $session -WorkbookPath $workbook -ExpectedText 'A1: text "arrow_up_A1"'

        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoRangeCellCount -WorkbookPath $workbook -Range 'A1:B2' -ExpectedCount 4

        Assert-HemoCell -FilePath $workbook -Addr 'A1' -InputText 'arrow_up_A1' -Value 'arrow_up_A1' -Display 'arrow_up_A1'
        Assert-HemoCell -FilePath $workbook -Addr 'B1' -InputText 'arrow_right_B1' -Value 'arrow_right_B1' -Display 'arrow_right_B1'
        Assert-HemoCell -FilePath $workbook -Addr 'B2' -InputText 'arrow_down_B2' -Value 'arrow_down_B2' -Display 'arrow_down_B2'
        Assert-HemoCell -FilePath $workbook -Addr 'A2' -InputText 'arrow_left_A2' -Value 'arrow_left_A2' -Display 'arrow_left_A2'
    } finally {
        if ($null -ne $session) {
            Stop-HemoSession -Session $session
        }
    }
}

function Invoke-TestInsertCommitAndCancel {
    $session = $null
    $workspace = New-HemoTestWorkspace -Name '02-insert-commit' -SeedContent "hemo 1`nsheet `"Insert`"`n"
    $workbook = $workspace.FilePath

    try {
        $session = Start-HemoSession -FilePath $workbook

        # Enter Insert via i; Esc commits and returns to Normal.
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'via_i_esc'
        Send-HemoKeys -Session $session -Keys 'escape'

        # Normal-mode l proves Esc returned to Normal.
        Send-HemoKeys -Session $session -Keys 'l'

        # Enter Insert via Normal Enter.
        Send-HemoKeys -Session $session -Keys 'enter'
        Send-HemoText -Session $session -Text 'via_enter'
        Send-HemoKeys -Session $session -Keys 'escape'

        # Commit a baseline value at C1, then cancel an edit with Ctrl+c.
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'enter'
        Send-HemoText -Session $session -Text 'keep_C1'
        Send-HemoKeys -Session $session -Keys 'escape'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text '_canceled'
        Send-HemoKeys -Session $session -Keys 'ctrl+c'

        # Normal-mode l proves Ctrl+c returned to Normal.
        Send-HemoKeys -Session $session -Keys 'l'

        # Enter commits and moves down: D1 -> D2.
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'enter_down_D1'
        Send-HemoKeys -Session $session -Keys 'enter'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'at_D2'
        Send-HemoKeys -Session $session -Keys 'escape'

        # Shift+Enter commits and moves up: E2 -> E1.
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'shift_enter_up_E2'
        Send-HemoKeys -Session $session -Keys 'shift+enter'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'at_E1'
        Send-HemoKeys -Session $session -Keys 'escape'

        # Tab commits and moves right: F1 -> G1.
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'tab_right_F1'
        Send-HemoKeys -Session $session -Keys 'tab'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'at_G1'
        Send-HemoKeys -Session $session -Keys 'escape'

        # Shift+Tab commits and moves left: H1 -> G1.
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'shift_tab_left_H1'
        Send-HemoKeys -Session $session -Keys 'shift+tab'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text '_back'
        Send-HemoKeys -Session $session -Keys 'escape'

        Send-HemoSaveAndWait -Session $session -WorkbookPath $workbook -ExpectedText 'H1: text "shift_tab_left_H1"'

        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoRangeCellCount -WorkbookPath $workbook -Range 'A1:H2' -ExpectedCount 10

        Assert-HemoCell -FilePath $workbook -Addr 'A1' -InputText 'via_i_esc' -Value 'via_i_esc' -Display 'via_i_esc'
        Assert-HemoCell -FilePath $workbook -Addr 'B1' -InputText 'via_enter' -Value 'via_enter' -Display 'via_enter'
        Assert-HemoCell -FilePath $workbook -Addr 'C1' -InputText 'keep_C1' -Value 'keep_C1' -Display 'keep_C1'
        Assert-HemoCell -FilePath $workbook -Addr 'D1' -InputText 'enter_down_D1' -Value 'enter_down_D1' -Display 'enter_down_D1'
        Assert-HemoCell -FilePath $workbook -Addr 'D2' -InputText 'at_D2' -Value 'at_D2' -Display 'at_D2'
        Assert-HemoCell -FilePath $workbook -Addr 'E2' -InputText 'shift_enter_up_E2' -Value 'shift_enter_up_E2' -Display 'shift_enter_up_E2'
        Assert-HemoCell -FilePath $workbook -Addr 'E1' -InputText 'at_E1' -Value 'at_E1' -Display 'at_E1'
        Assert-HemoCell -FilePath $workbook -Addr 'F1' -InputText 'tab_right_F1' -Value 'tab_right_F1' -Display 'tab_right_F1'
        Assert-HemoCell -FilePath $workbook -Addr 'G1' -InputText 'at_G1_back' -Value 'at_G1_back' -Display 'at_G1_back'
        Assert-HemoCell -FilePath $workbook -Addr 'H1' -InputText 'shift_tab_left_H1' -Value 'shift_tab_left_H1' -Display 'shift_tab_left_H1'
    } finally {
        if ($null -ne $session) {
            Stop-HemoSession -Session $session
        }
    }
}

function Invoke-TestDataEntryAndRecalculation {
    $session = $null
    $workspace = New-HemoTestWorkspace -Name '02-data-entry' -SeedContent "hemo 1`nsheet `"Budget`"`n"
    $workbook = $workspace.FilePath

    try {
        $session = Start-HemoSession -FilePath $workbook

        # A2 = Rent, A3 = Food (Enter commits and moves down).
        Send-HemoKeys -Session $session -Keys 'j'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'Rent'
        Send-HemoKeys -Session $session -Keys 'enter'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'Food'
        Send-HemoKeys -Session $session -Keys 'enter'

        # Move from A4 to B2.
        Send-HemoKeys -Session $session -Keys 'k'
        Send-HemoKeys -Session $session -Keys 'k'
        Send-HemoKeys -Session $session -Keys 'l'

        # B2 = 1200, B3 = 350.5, B4 = =SUM(B2:B3), B5 = true, B6 = =B4*(1+B5).
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text '1200'
        Send-HemoKeys -Session $session -Keys 'enter'

        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text '350.5'
        Send-HemoKeys -Session $session -Keys 'enter'

        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text '=SUM(B2:B3)'
        Send-HemoKeys -Session $session -Keys 'enter'

        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text 'true'
        Send-HemoKeys -Session $session -Keys 'enter'

        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text '=B4*(1+B5)'
        Send-HemoKeys -Session $session -Keys 'escape'

        Send-HemoSaveAndWait -Session $session -WorkbookPath $workbook -ExpectedText 'B6: formula "=B4*(1+B5)"'

        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoRangeCellCount -WorkbookPath $workbook -Range 'A1:B6' -ExpectedCount 7

        Assert-HemoCell -FilePath $workbook -Addr 'A2' -InputText 'Rent' -Value 'Rent' -Display 'Rent'
        Assert-HemoCell -FilePath $workbook -Addr 'A3' -InputText 'Food' -Value 'Food' -Display 'Food'
        Assert-HemoCell -FilePath $workbook -Addr 'B2' -InputText '1200' -Value 1200 -Display '1200'
        Assert-HemoCell -FilePath $workbook -Addr 'B3' -InputText '350.5' -Value 350.5 -Display '350.5'
        Assert-HemoCell -FilePath $workbook -Addr 'B4' -InputText '=SUM(B2:B3)' -Value 1550.5 -Display '1550.5'
        Assert-HemoCell -FilePath $workbook -Addr 'B5' -InputText 'true' -Value $true -Display 'TRUE'
        Assert-HemoCell -FilePath $workbook -Addr 'B6' -InputText '=B4*(1+B5)' -Value 3101 -Display '3101'

        Assert-HemoCellKind -WorkbookPath $workbook -Addr 'A2' -InputKind 'text' -ValueKind 'text'
        Assert-HemoCellKind -WorkbookPath $workbook -Addr 'A3' -InputKind 'text' -ValueKind 'text'
        Assert-HemoCellKind -WorkbookPath $workbook -Addr 'B2' -InputKind 'number' -ValueKind 'number'
        Assert-HemoCellKind -WorkbookPath $workbook -Addr 'B3' -InputKind 'number' -ValueKind 'number'
        Assert-HemoCellKind -WorkbookPath $workbook -Addr 'B4' -InputKind 'formula' -ValueKind 'number'
        Assert-HemoCellKind -WorkbookPath $workbook -Addr 'B5' -InputKind 'bool' -ValueKind 'bool'
        Assert-HemoCellKind -WorkbookPath $workbook -Addr 'B6' -InputKind 'formula' -ValueKind 'number'

        # Edit B2 from 1200 to 1500 and verify dependent formulas recalculate.
        Send-HemoKeys -Session $session -Keys 'g'
        Send-HemoKeys -Session $session -Keys 'g'
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'j'
        Send-HemoKeys -Session $session -Keys 'i'
        foreach ($idx in 1..4) {
            Send-HemoKeys -Session $session -Keys 'backspace'
        }
        Send-HemoText -Session $session -Text '1500'
        Send-HemoKeys -Session $session -Keys 'escape'

        Send-HemoSaveAndWait -Session $session -WorkbookPath $workbook -ExpectedText 'B2: number 1500'

        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoRangeCellCount -WorkbookPath $workbook -Range 'A1:B6' -ExpectedCount 7

        Assert-HemoCell -FilePath $workbook -Addr 'B2' -InputText '1500' -Value 1500 -Display '1500'
        Assert-HemoCell -FilePath $workbook -Addr 'B3' -InputText '350.5' -Value 350.5 -Display '350.5'
        Assert-HemoCell -FilePath $workbook -Addr 'B4' -InputText '=SUM(B2:B3)' -Value 1850.5 -Display '1850.5'
        Assert-HemoCell -FilePath $workbook -Addr 'B5' -InputText 'true' -Value $true -Display 'TRUE'
        Assert-HemoCell -FilePath $workbook -Addr 'B6' -InputText '=B4*(1+B5)' -Value 3701 -Display '3701'

        Assert-HemoCellKind -WorkbookPath $workbook -Addr 'B2' -InputKind 'number' -ValueKind 'number'
        Assert-HemoCellKind -WorkbookPath $workbook -Addr 'B4' -InputKind 'formula' -ValueKind 'number'
        Assert-HemoCellKind -WorkbookPath $workbook -Addr 'B6' -InputKind 'formula' -ValueKind 'number'
    } finally {
        if ($null -ne $session) {
            Stop-HemoSession -Session $session
        }
    }
}

function Invoke-TestInvalidFormulaRejection {
    $session = $null
    $workspace = New-HemoTestWorkspace -Name '02-invalid-formula' -SeedContent "hemo 1`nsheet `"Reject`"`n"
    $workbook = $workspace.FilePath

    try {
        $session = Start-HemoSession -FilePath $workbook

        # Move to C1 and commit a valid formula.
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'l'
        Send-HemoKeys -Session $session -Keys 'i'
        Send-HemoText -Session $session -Text '=10+5'
        Send-HemoKeys -Session $session -Keys 'escape'

        # Re-enter Insert on C1, replace with an invalid formula, commit via Enter.
        Send-HemoKeys -Session $session -Keys 'i'
        foreach ($idx in 1..5) {
            Send-HemoKeys -Session $session -Keys 'backspace'
        }
        Send-HemoText -Session $session -Text '=SUM('
        Send-HemoKeys -Session $session -Keys 'enter'

        # Return to C1 and attempt the same invalid formula with Esc.
        Send-HemoKeys -Session $session -Keys 'k'
        Send-HemoKeys -Session $session -Keys 'i'
        foreach ($idx in 1..5) {
            Send-HemoKeys -Session $session -Keys 'backspace'
        }
        Send-HemoText -Session $session -Text '=SUM('
        Send-HemoKeys -Session $session -Keys 'escape'

        Send-HemoSaveAndWait -Session $session -WorkbookPath $workbook -ExpectedText 'C1: formula "=10+5"'

        Assert-HemoCheckOk -WorkbookPath $workbook
        Assert-HemoRangeCellCount -WorkbookPath $workbook -Range 'A1:C2' -ExpectedCount 1

        Assert-HemoCell -FilePath $workbook -Addr 'C1' -InputText '=10+5' -Value 15 -Display '15'
        Assert-HemoCellKind -WorkbookPath $workbook -Addr 'C1' -InputKind 'formula' -ValueKind 'number'

        $raw = [System.IO.File]::ReadAllText($workbook)
        Assert-HemoTrue -Condition (-not $raw.Contains('=SUM(')) -Message ("rejected invalid formula leaked into saved workbook: " + $raw)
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
    @{ Name = 'NormalLetterMotionsAndJumps'; Run = { Invoke-TestLetterMotionsAndJumps } },
    @{ Name = 'ArrowMotions'; Run = { Invoke-TestArrowMotions } },
    @{ Name = 'InsertCommitAndCancel'; Run = { Invoke-TestInsertCommitAndCancel } },
    @{ Name = 'DataEntryAndRecalculation'; Run = { Invoke-TestDataEntryAndRecalculation } },
    @{ Name = 'InvalidFormulaRejection'; Run = { Invoke-TestInvalidFormulaRejection } }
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

Write-Host ("Data entry and nav summary: " + $passed + " passed, " + $failed + " failed, " + $cases.Count + " total")
if ($failed -gt 0) {
    foreach ($f in $failures) {
        Write-Host ("  - " + $f) -ForegroundColor Red
    }
    exit 1
}
exit 0
