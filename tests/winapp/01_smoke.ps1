$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'HemogridWinApp.psm1') -Force

$failure = $null
$session = $null
$capture = ($env:HEMO_WINAPP_CAPTURE -eq '1')

try {
    Assert-WinAppReady | Out-Null

    $seed = "hemo 1`nsheet `"Smoke`"`n"
    $workspace = New-HemoTestWorkspace -Name 'smoke' -SeedContent $seed
    $workbook = $workspace.FilePath

    $session = Start-HemoSession -FilePath $workbook

    $tree = Get-HemoUiTree -Session $session
    Assert-HemoTrue -Condition (($tree.Trim().Length -gt 0) -and ($tree -match 'Hemogrid')) -Message ("winapp ui inspect did not return a Hemogrid window tree. Output: " + $tree)

    if ($capture) {
        [void](Save-HemoScreenshot -Session $session -Name 'smoke-start')
    }

    Send-HemoKeys -Session $session -Keys 'i'
    Send-HemoText -Session $session -Text 'Hello Hemogrid'
    Send-HemoKeys -Session $session -Keys 'escape'

    if ($capture) {
        [void](Save-HemoScreenshot -Session $session -Name 'smoke-edited')
    }

    Send-HemoKeys -Session $session -Keys ':'
    Send-HemoKeys -Session $session -Keys 'w'
    Send-HemoKeys -Session $session -Keys 'enter'

    $saveDeadline = [DateTime]::UtcNow.AddMilliseconds(2000)
    while ([DateTime]::UtcNow -lt $saveDeadline) {
        if (Test-Path -LiteralPath $workbook) {
            $savedNow = [System.IO.File]::ReadAllText($workbook)
            if ($savedNow -match 'A1: text "Hello Hemogrid"') { break }
        }
        Start-Sleep -Milliseconds 100
    }

    if ($capture) {
        [void](Save-HemoScreenshot -Session $session -Name 'smoke-saved')
    }

    Send-HemoKeys -Session $session -Keys ':'
    Send-HemoKeys -Session $session -Keys 'q'
    Send-HemoKeys -Session $session -Keys 'enter'

    $exited = $session.Process.WaitForExit(3000)
    Assert-HemoTrue -Condition $exited -Message 'hemo.exe did not exit within 3000 ms after :q enter.'
    $exitCode = $session.Process.ExitCode
    Assert-HemoTrue -Condition ($exitCode -eq 0) -Message ("hemo.exe exited with code " + $exitCode + " (expected 0).")

    $check = Invoke-HemoCli -Arguments @('check', $workbook)
    Assert-HemoTrue -Condition ($check.ExitCode -eq 0) -Message ("hemo check failed (exit " + $check.ExitCode + "): " + $check.Stdout.Trim() + " " + $check.Stderr.Trim())
    Assert-HemoTrue -Condition (($null -ne $check.Json) -and ($check.Json.ok -eq $true)) -Message ("hemo check did not report ok: " + $check.Stdout.Trim())

    Assert-HemoCell -FilePath $workbook -Addr 'A1' -InputText 'Hello Hemogrid' -Value 'Hello Hemogrid' -Display 'Hello Hemogrid'
    Write-Host ("Smoke test passed: A1 confirmed in " + $workbook)
} catch {
    $failure = $_
} finally {
    if ($null -ne $session) {
        Stop-HemoSession -Session $session
    }
}

if ($null -ne $failure) {
    Write-Host ("SMOKE TEST FAILED: " + $failure.Exception.Message) -ForegroundColor Red
    exit 1
}
exit 0
