# End-to-end verification of examples/acme_3statement_model.grid.
# Windows PowerShell 5.1 compatible, no external PowerShell modules.
# Baseline tie-out + 3 live sensitivity stress tests on isolated temp copies.
# Never modifies the committed workbook.

$ErrorActionPreference = 'Stop'

$script:RepoRoot = Split-Path -Parent $PSScriptRoot
$script:HemoExe = Join-Path $script:RepoRoot 'hemo.exe'
$script:Workbook = Join-Path $script:RepoRoot 'examples\acme_3statement_model.grid'
$script:Checks = New-Object System.Collections.ArrayList

function ConvertTo-QuotedArg {
    param([AllowNull()][string]$Argument)
    if ($null -eq $Argument) { $Argument = '' }
    if ($Argument.Length -eq 0) { return '""' }
    if ($Argument -notmatch '[\s"]') { return $Argument }
    return '"' + ($Argument -replace '"', '\"') + '"'
}

function Invoke-HemoProcess {
    param(
        [Parameter(Mandatory = $true)][string[]]$Arguments,
        [string]$StdinText = $null
    )

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $script:HemoExe
    $psi.Arguments = ((@($Arguments) | ForEach-Object { ConvertTo-QuotedArg ([string]$_) }) -join ' ')
    $psi.WorkingDirectory = $script:RepoRoot
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    if ($null -ne $StdinText) { $psi.RedirectStandardInput = $true }
    $psi.CreateNoWindow = $true
    $utf8 = New-Object System.Text.UTF8Encoding -ArgumentList $false
    $psi.StandardOutputEncoding = $utf8
    $psi.StandardErrorEncoding = $utf8

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $psi
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        [void]$process.Start()
        $outTask = $process.StandardOutput.ReadToEndAsync()
        $errTask = $process.StandardError.ReadToEndAsync()
        if ($null -ne $StdinText) {
            $process.StandardInput.Write($StdinText)
            $process.StandardInput.Close()
        }
        $stdout = $outTask.Result
        $stderr = $errTask.Result
        $process.WaitForExit()
        $clock.Stop()

        $json = $null
        $trimmed = $stdout.Trim()
        if ($trimmed.Length -gt 0) {
            try { $json = $trimmed | ConvertFrom-Json } catch { $json = $null }
        }
        return [pscustomobject]@{
            ExitCode = $process.ExitCode
            Stdout = $stdout
            Stderr = $stderr
            Json = $json
            ElapsedMs = $clock.Elapsed.TotalMilliseconds
        }
    } finally {
        $clock.Stop()
        $process.Dispose()
    }
}

function Add-Check {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][bool]$Passed,
        [string]$Detail = ''
    )
    [void]$script:Checks.Add([pscustomobject]@{
        Name = $Name
        Passed = $Passed
        Detail = $Detail
    })
}

function Test-CellHasError {
    param($Cell)
    if ($null -eq $Cell) { return $false }
    $errProp = $Cell.PSObject.Properties['error']
    if ($null -ne $errProp -and $null -ne $errProp.Value -and ([string]$errProp.Value).Length -gt 0) {
        return $true
    }
    $v = $Cell.value
    if ($null -ne $v -and ($v -is [pscustomobject])) {
        $vErr = $v.PSObject.Properties['error']
        if ($null -ne $vErr -and $null -ne $vErr.Value -and ([string]$vErr.Value).Length -gt 0) {
            return $true
        }
    }
    return $false
}

function ConvertTo-DoubleOrNull {
    param($Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [bool]) { return $null }
    try {
        $d = [double]$Value
        if ([double]::IsNaN($d) -or [double]::IsInfinity($d)) { return $null }
        return $d
    } catch {
        return $null
    }
}

function Invoke-ReadCompact {
    param(
        [Parameter(Mandatory = $true)][string]$File,
        [Parameter(Mandatory = $true)][string]$Sheet,
        [Parameter(Mandatory = $true)][string]$Range
    )
    $res = Invoke-HemoProcess -Arguments @('read', $File, '--sheet', $Sheet, '--range', $Range, '--compact')
    $cells = @()
    if ($res.ExitCode -eq 0 -and $null -ne $res.Json -and $res.Json.ok) {
        if ($null -ne $res.Json.data) {
            $cells = @($res.Json.data.cells)
        }
    }
    return [pscustomobject]@{
        Result = $res
        Cells = $cells
    }
}

function Find-Cell {
    param($Cells, [string]$Addr)
    foreach ($c in @($Cells)) {
        if ($null -ne $c -and ([string]$c.addr).ToUpperInvariant() -eq $Addr.ToUpperInvariant()) {
            return $c
        }
    }
    return $null
}

function Invoke-CheckOn {
    param([string]$File)
    $res = Invoke-HemoProcess -Arguments @('check', $File)
    $ok = ($res.ExitCode -eq 0) -and ($null -ne $res.Json) -and ($res.Json.ok -eq $true)
    return [pscustomobject]@{ Result = $res; Ok = $ok }
}

function Test-BalanceZeroForFile {
    param([string]$File)
    $read = Invoke-ReadCompact -File $File -Sheet 'BalanceSheet' -Range 'B28:H28'
    $cells = @($read.Cells)
    $zeroOk = ($read.Result.ExitCode -eq 0) -and ($cells.Count -eq 7)
    $maxAbs = 0.0
    $allDash = $true
    if ($zeroOk) {
        foreach ($c in $cells) {
            if (Test-CellHasError $c) { $zeroOk = $false }
            $v = ConvertTo-DoubleOrNull $c.value
            if ($null -eq $v) {
                $zeroOk = $false
            } else {
                if ([Math]::Abs($v) -gt $maxAbs) { $maxAbs = [Math]::Abs($v) }
                if ([Math]::Abs($v) -ge 1e-6) { $zeroOk = $false }
            }
            if (([string]$c.display) -ne '-') { $allDash = $false }
        }
    }
    if (-not $allDash) { $zeroOk = $false }
    $detail = $cells.Count.ToString() + ' years, max|check|=' + $maxAbs.ToString('0.######', [System.Globalization.CultureInfo]::InvariantCulture) + ', display=' + $(if ($allDash) { "'-' x" + $cells.Count } else { 'mismatch' })
    return [pscustomobject]@{ Ok = $zeroOk; Detail = $detail }
}

function Read-PriceAndDisplay {
    param([string]$File)
    $read = Invoke-ReadCompact -File $File -Sheet 'DCF' -Range 'B26'
    $cell = Find-Cell -Cells $read.Cells -Addr 'B26'
    if ($null -eq $cell -or (Test-CellHasError $cell)) {
        return [pscustomobject]@{ Ok = $false; Value = $null; Display = '' }
    }
    $v = ConvertTo-DoubleOrNull $cell.value
    if ($null -eq $v) {
        return [pscustomobject]@{ Ok = $false; Value = $null; Display = '' }
    }
    return [pscustomobject]@{ Ok = $true; Value = $v; Display = [string]$cell.display }
}

function Format-Invariant {
    param([double]$Value)
    return $Value.ToString('0.############', [System.Globalization.CultureInfo]::InvariantCulture)
}

function Get-FileSha256 {
    param([string]$Path)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.IO.File]::ReadAllBytes($Path)
        $hash = $sha.ComputeHash($bytes)
        return ([System.BitConverter]::ToString($hash) -replace '-', '')
    } finally {
        $sha.Dispose()
    }
}

function Get-GzipLength {
    param([byte[]]$Bytes)
    $ms = New-Object System.IO.MemoryStream
    $gz = New-Object System.IO.Compression.GZipStream -ArgumentList $ms, ([System.IO.Compression.CompressionMode]::Compress), $true
    try {
        $gz.Write($Bytes, 0, $Bytes.Length)
        $gz.Flush()
        $gz.Close()
        return [int64]$ms.Length
    } finally {
        $ms.Dispose()
    }
}

if (-not (Test-Path -LiteralPath $script:HemoExe)) {
    Write-Host ("FAIL: hemo.exe not found at '" + $script:HemoExe + "'. Build it first.") -ForegroundColor Red
    exit 1
}
if (-not (Test-Path -LiteralPath $script:Workbook)) {
    Write-Host ("FAIL: workbook not found at '" + $script:Workbook + "'.") -ForegroundColor Red
    exit 1
}

$originalHash = Get-FileSha256 -Path $script:Workbook
$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('hemo-p19b-verify-' + [Guid]::NewGuid().ToString('N').Substring(0, 8) + '-' + $PID)
$inv = [System.Globalization.CultureInfo]::InvariantCulture

try {
    # ------------------------------------------------------------------
    # 1. Clean check and file metrics
    # ------------------------------------------------------------------
    $checkRes = Invoke-CheckOn -File $script:Workbook
    $coldMs = [Math]::Round($checkRes.Result.ElapsedMs, 1)
    $checkJson = $checkRes.Result.Json
    $checkData = $null
    if ($null -ne $checkJson -and $null -ne $checkJson.PSObject.Properties['data']) { $checkData = $checkJson.data }
    $sheets = 0
    $cells = 0
    $formulas = 0
    $diagnostics = -1
    if ($null -ne $checkData) {
        $sheets = [int]$checkData.sheets
        $cells = [int]$checkData.cells
        $formulas = [int]$checkData.formulas
        $diagnostics = [int]$checkData.diagnostics
    }
    Add-Check -Name 'Clean check (exit 0, 5 sheets, 0 diagnostics)' -Passed ($checkRes.Ok -and $checkRes.Result.ExitCode -eq 0 -and $sheets -eq 5 -and $diagnostics -eq 0) -Detail ("exit=" + $checkRes.Result.ExitCode + ', sheets=' + $sheets + ', diagnostics=' + $diagnostics)

    $rawBytes = [System.IO.File]::ReadAllBytes($script:Workbook)
    $rawLength = [int64]$rawBytes.Length
    $gzipLength = Get-GzipLength -Bytes $rawBytes
    $rawKb = [Math]::Round(([double]$rawLength / 1024.0), 1)
    $gzipKb = [Math]::Round(([double]$gzipLength / 1024.0), 1)
    Add-Check -Name 'File metrics measured (raw/gzip/cold-load)' -Passed ($rawLength -gt 0 -and $gzipLength -gt 0 -and $gzipLength -lt $rawLength -and $coldMs -gt 0) -Detail ((($rawLength.ToString('N0', $inv)) + ' B raw, ' + $gzipLength.ToString('N0', $inv)) + ' B gzip, ' + $coldMs.ToString('0.0', $inv) + ' ms')

    # Per-sheet populated cell / formula / error counts across all 5 sheets.
    $sheetNames = @('Assumptions', 'IncomeStatement', 'BalanceSheet', 'CashFlow', 'DCF')
    $sheetRows = New-Object System.Collections.ArrayList
    $totalSheetCells = 0
    $totalSheetFormulas = 0
    $totalSheetErrors = 0
    foreach ($sheetName in $sheetNames) {
        $sheetRead = Invoke-ReadCompact -File $script:Workbook -Sheet $sheetName -Range 'A1:H60'
        $sCells = @($sheetRead.Cells)
        $sFormulas = 0
        $sErrors = 0
        foreach ($c in $sCells) {
            if ($null -ne $c.PSObject.Properties['formula']) { $sFormulas += 1 }
            if (Test-CellHasError $c) { $sErrors += 1 }
        }
        $totalSheetCells += $sCells.Count
        $totalSheetFormulas += $sFormulas
        $totalSheetErrors += $sErrors
        [void]$sheetRows.Add([pscustomobject]@{
            Sheet = $sheetName
            Cells = $sCells.Count
            Formulas = $sFormulas
            Errors = $sErrors
        })
    }
    Add-Check -Name 'All 5 sheets readable with zero error values' -Passed ($totalSheetErrors -eq 0 -and $totalSheetCells -eq $cells -and $totalSheetFormulas -eq $formulas) -Detail ('cells=' + $totalSheetCells + ', formulas=' + $totalSheetFormulas + ', errors=' + $totalSheetErrors)

    # ------------------------------------------------------------------
    # 2. Baseline tie-out
    # ------------------------------------------------------------------
    $bsBase = Test-BalanceZeroForFile -File $script:Workbook
    Add-Check -Name 'Balance Sheet Check B28:H28 = 0 and display "-"' -Passed $bsBase.Ok -Detail $bsBase.Detail

    $bridgeRead = Invoke-ReadCompact -File $script:Workbook -Sheet 'DCF' -Range 'B18:B26'
    $evCell = Find-Cell -Cells $bridgeRead.Cells -Addr 'B21'
    $eqCell = Find-Cell -Cells $bridgeRead.Cells -Addr 'B24'
    $priceCell = Find-Cell -Cells $bridgeRead.Cells -Addr 'B26'
    $evVal = $null
    $eqVal = $null
    $priceVal = $null
    if ($null -ne $evCell -and -not (Test-CellHasError $evCell)) { $evVal = ConvertTo-DoubleOrNull $evCell.value }
    if ($null -ne $eqCell -and -not (Test-CellHasError $eqCell)) { $eqVal = ConvertTo-DoubleOrNull $eqCell.value }
    if ($null -ne $priceCell -and -not (Test-CellHasError $priceCell)) { $priceVal = ConvertTo-DoubleOrNull $priceCell.value }
    $bridgeOk = ($bridgeRead.Result.ExitCode -eq 0) -and ($null -ne $evVal) -and ($null -ne $eqVal) -and ($null -ne $priceVal) -and ($evVal -gt 0) -and ($eqVal -gt 0) -and ($priceVal -gt 0)
    $evDisplay = if ($null -ne $evCell) { [string]$evCell.display } else { '' }
    $eqDisplay = if ($null -ne $eqCell) { [string]$eqCell.display } else { '' }
    $priceDisplay = if ($null -ne $priceCell) { [string]$priceCell.display } else { '' }
    Add-Check -Name 'DCF EV / Equity / Share Price positive finite' -Passed $bridgeOk -Detail ('EV=' + $evDisplay + ', Equity=' + $eqDisplay + ', Price=' + $priceDisplay)

    $sensRead = Invoke-ReadCompact -File $script:Workbook -Sheet 'DCF' -Range 'C30:G34'
    $sensCells = @($sensRead.Cells)
    $sensErrors = 0
    $sensPositive = 0
    $sensMin = $null
    $sensMax = $null
    foreach ($c in $sensCells) {
        if (Test-CellHasError $c) {
            $sensErrors += 1
            continue
        }
        $v = ConvertTo-DoubleOrNull $c.value
        if ($null -ne $v -and $v -gt 0) {
            $sensPositive += 1
            if ($null -eq $sensMin -or $v -lt $sensMin) { $sensMin = $v }
            if ($null -eq $sensMax -or $v -gt $sensMax) { $sensMax = $v }
        }
    }
    $sensOk = ($sensRead.Result.ExitCode -eq 0) -and ($sensCells.Count -eq 25) -and ($sensErrors -eq 0) -and ($sensPositive -eq 25)
    $sensMinDisplay = ''
    $sensMaxDisplay = ''
    foreach ($c in $sensCells) {
        $v = ConvertTo-DoubleOrNull $c.value
        if ($null -ne $v -and $null -ne $sensMin -and $v -eq $sensMin -and $sensMinDisplay.Length -eq 0) { $sensMinDisplay = [string]$c.display }
        if ($null -ne $v -and $null -ne $sensMax -and $v -eq $sensMax -and $sensMaxDisplay.Length -eq 0) { $sensMaxDisplay = [string]$c.display }
    }
    Add-Check -Name 'Sensitivity table C30:G34: 25 cells, 0 errors' -Passed $sensOk -Detail ('cells=' + $sensCells.Count + ', errors=' + $sensErrors + ', range ' + $sensMinDisplay + ' .. ' + $sensMaxDisplay)

    $explainIs = Invoke-HemoProcess -Arguments @('explain', $script:Workbook, 'B24', '--sheet', 'IncomeStatement')
    $isSteps = @()
    $isSheetList = @()
    $isOk = ($explainIs.ExitCode -eq 0) -and ($null -ne $explainIs.Json) -and ($explainIs.Json.ok -eq $true)
    if ($isOk) {
        $isSteps = @($explainIs.Json.data.steps)
        $isSheetList = @($isSteps | ForEach-Object { [string]$_.sheet } | Select-Object -Unique)
    }
    Add-Check -Name 'Explain Net Income (IncomeStatement!B24) multi-sheet' -Passed ($isOk -and $isSteps.Count -gt 1 -and $isSheetList.Count -ge 2) -Detail ('exit=' + $explainIs.ExitCode + ', steps=' + $isSteps.Count + ', sheets=' + ($isSheetList -join ','))

    $explainDcf = Invoke-HemoProcess -Arguments @('explain', $script:Workbook, 'B26', '--sheet', 'DCF')
    $dcfSteps = @()
    $dcfSheetList = @()
    $dcfOk = ($explainDcf.ExitCode -eq 0) -and ($null -ne $explainDcf.Json) -and ($explainDcf.Json.ok -eq $true)
    if ($dcfOk) {
        $dcfSteps = @($explainDcf.Json.data.steps)
        $dcfSheetList = @($dcfSteps | ForEach-Object { [string]$_.sheet } | Select-Object -Unique)
    }
    Add-Check -Name 'Explain Implied Share Price (DCF!B26) multi-sheet' -Passed ($dcfOk -and $dcfSteps.Count -gt 1 -and $dcfSheetList.Count -ge 2) -Detail ('exit=' + $explainDcf.ExitCode + ', steps=' + $dcfSteps.Count + ', sheets=' + ($dcfSheetList.Count) + ' [' + ($dcfSheetList -join ',') + ']')

    # ------------------------------------------------------------------
    # 3. Live sensitivity stress tests on isolated temp copies
    # ------------------------------------------------------------------
    New-Item -ItemType Directory -Force -Path $tempRoot | Out-Null

    $growthRead = Invoke-ReadCompact -File $script:Workbook -Sheet 'Assumptions' -Range 'B6:B10'
    $growthValues = @()
    foreach ($addr in @('B6', 'B7', 'B8', 'B9', 'B10')) {
        $gc = Find-Cell -Cells $growthRead.Cells -Addr $addr
        $gv = $null
        if ($null -ne $gc) { $gv = ConvertTo-DoubleOrNull $gc.value }
        $growthValues += $gv
    }

    $waccRead = Invoke-ReadCompact -File $script:Workbook -Sheet 'Assumptions' -Range 'B34'
    $waccCell = Find-Cell -Cells $waccRead.Cells -Addr 'B34'
    $waccBase = $null
    if ($null -ne $waccCell) { $waccBase = ConvertTo-DoubleOrNull $waccCell.value }

    # --- Stress 1: Upside Growth (+2% each forecast year) ---
    $s1File = Join-Path $tempRoot 'stress1_upside.grid'
    Copy-Item -LiteralPath $script:Workbook -Destination $s1File
    $s1Commands = @()
    $s1Vals = @()
    $growthAvailable = ($growthValues.Count -eq 5)
    if ($growthAvailable) {
        foreach ($gv in $growthValues) {
            if ($null -eq $gv) { $growthAvailable = $false }
        }
    }
    if ($growthAvailable) {
        $rowAddrs = @('B6', 'B7', 'B8', 'B9', 'B10')
        for ($i = 0; $i -lt 5; $i++) {
            $newGrowth = [Math]::Round([double]$growthValues[$i] + 0.02, 10)
            $s1Vals += $newGrowth
            $s1Commands += ('set ' + $rowAddrs[$i] + ' ' + (Format-Invariant $newGrowth))
        }
    }
    $s1MutateOk = $false
    if ($growthAvailable) {
        $s1Mutate = Invoke-HemoProcess -Arguments @('mutate', $s1File, '--stdin', '--force') -StdinText (($s1Commands -join "`n") + "`n")
        $s1MutateOk = ($s1Mutate.ExitCode -eq 0) -and ($null -ne $s1Mutate.Json) -and ($s1Mutate.Json.ok -eq $true)
    }
    Add-Check -Name 'Stress 1 Upside Growth: mutate 5 growth inputs' -Passed $s1MutateOk -Detail (($s1Vals | ForEach-Object { Format-Invariant $_ }) -join ',')

    $s1Check = Invoke-CheckOn -File $s1File
    Add-Check -Name 'Stress 1: hemo check exit 0, 0 diagnostics' -Passed $s1Check.Ok -Detail ('exit=' + $s1Check.Result.ExitCode)

    $s1Bs = Test-BalanceZeroForFile -File $s1File
    Add-Check -Name 'Stress 1: Balance Sheet Check stays 0 all 7 years' -Passed $s1Bs.Ok -Detail $s1Bs.Detail

    $s1Price = Read-PriceAndDisplay -File $s1File
    $s1PriceOk = $s1Price.Ok -and ($null -ne $priceVal) -and ($s1Price.Value -gt $priceVal)
    $s1PriceDetail = 'n/a'
    if ($s1Price.Ok -and $null -ne $priceVal) {
        $delta = $s1Price.Value - $priceVal
        $s1PriceDetail = ($priceDisplay + ' -> ' + $s1Price.Display + ' (' + $(if ($delta -ge 0) { '+' } else { '' }) + $delta.ToString('0.00', $inv) + ')')
    }
    Add-Check -Name 'Stress 1: Implied Share Price increases vs baseline' -Passed $s1PriceOk -Detail $s1PriceDetail

    # --- Stress 2: Higher WACC (10% -> 12%) ---
    $s2File = Join-Path $tempRoot 'stress2_wacc.grid'
    Copy-Item -LiteralPath $script:Workbook -Destination $s2File
    $waccNew = 0.12
    if ($null -ne $waccBase) { $waccNew = [Math]::Round([double]$waccBase + 0.02, 10) }
    $s2Mutate = Invoke-HemoProcess -Arguments @('mutate', $s2File, '--cmd', ('set B34 ' + (Format-Invariant $waccNew)), '--force')
    $s2MutateOk = ($s2Mutate.ExitCode -eq 0) -and ($null -ne $s2Mutate.Json) -and ($s2Mutate.Json.ok -eq $true)
    Add-Check -Name 'Stress 2 Higher WACC: mutate WACC input' -Passed $s2MutateOk -Detail ('WACC ' + (Format-Invariant $(if ($null -ne $waccBase) { [double]$waccBase } else { 0.0 })) + ' -> ' + (Format-Invariant $waccNew))

    $s2Check = Invoke-CheckOn -File $s2File
    Add-Check -Name 'Stress 2: hemo check exit 0, 0 diagnostics' -Passed $s2Check.Ok -Detail ('exit=' + $s2Check.Result.ExitCode)

    $s2Bs = Test-BalanceZeroForFile -File $s2File
    Add-Check -Name 'Stress 2: Balance Sheet Check stays 0 all 7 years' -Passed $s2Bs.Ok -Detail $s2Bs.Detail

    $s2Price = Read-PriceAndDisplay -File $s2File
    $s2PriceOk = $s2Price.Ok -and ($null -ne $priceVal) -and ($s2Price.Value -lt $priceVal)
    $s2PriceDetail = 'n/a'
    if ($s2Price.Ok -and $null -ne $priceVal) {
        $delta2 = $s2Price.Value - $priceVal
        $s2PriceDetail = ($priceDisplay + ' -> ' + $s2Price.Display + ' (' + $delta2.ToString('0.00', $inv) + ')')
    }
    Add-Check -Name 'Stress 2: Implied Share Price decreases vs baseline' -Passed $s2PriceOk -Detail $s2PriceDetail

    # --- Stress 3: Zero-Revenue DIV() Resilience (FY26E growth = -1) ---
    $s3File = Join-Path $tempRoot 'stress3_zero_revenue.grid'
    Copy-Item -LiteralPath $script:Workbook -Destination $s3File
    $s3Mutate = Invoke-HemoProcess -Arguments @('mutate', $s3File, '--cmd', 'set B6 -1', '--force')
    $s3MutateOk = ($s3Mutate.ExitCode -eq 0) -and ($null -ne $s3Mutate.Json) -and ($s3Mutate.Json.ok -eq $true)
    Add-Check -Name 'Stress 3 Zero-Revenue: mutate FY26E growth = -1' -Passed $s3MutateOk -Detail ('exit=' + $s3Mutate.ExitCode)

    $s3Check = Invoke-CheckOn -File $s3File
    Add-Check -Name 'Stress 3: hemo check exit 0, 0 diagnostics' -Passed $s3Check.Ok -Detail ('exit=' + $s3Check.Result.ExitCode)

    $s3Read = Invoke-ReadCompact -File $s3File -Sheet 'IncomeStatement' -Range 'B6:H26'
    $s3Cells = @($s3Read.Cells)
    $s3Errors = 0
    foreach ($c in $s3Cells) {
        if (Test-CellHasError $c) { $s3Errors += 1 }
    }
    $d6Cell = Find-Cell -Cells $s3Cells -Addr 'D6'
    $d6Zero = $false
    if ($null -ne $d6Cell -and -not (Test-CellHasError $d6Cell)) {
        $d6Val = ConvertTo-DoubleOrNull $d6Cell.value
        if ($null -ne $d6Val -and [Math]::Abs($d6Val) -lt 1e-9) { $d6Zero = $true }
    }
    $marginRows = @('10', '17', '20', '25')
    $marginCells = 0
    $marginZero = 0
    $marginDisplayOk = 0
    foreach ($r in $marginRows) {
        foreach ($col in @('D', 'E', 'F', 'G', 'H')) {
            $mc = Find-Cell -Cells $s3Cells -Addr ($col + $r)
            $marginCells += 1
            if ($null -ne $mc -and -not (Test-CellHasError $mc)) {
                $mv = ConvertTo-DoubleOrNull $mc.value
                if ($null -ne $mv -and [Math]::Abs($mv) -lt 1e-9) { $marginZero += 1 }
                if (([string]$mc.display) -eq '0.0%') { $marginDisplayOk += 1 }
            }
        }
    }
    Add-Check -Name 'Stress 3: zero error values across IncomeStatement' -Passed ($s3Read.Result.ExitCode -eq 0 -and $s3Errors -eq 0 -and $s3Cells.Count -gt 0) -Detail ('cells=' + $s3Cells.Count + ', errors=' + $s3Errors)

    Add-Check -Name 'Stress 3: revenue D6=0, forecast margins 0.0%' -Passed ($d6Zero -and $marginZero -eq 20 -and $marginDisplayOk -eq 20) -Detail ('D6=' + $(if ($null -ne $d6Cell) { [string]$d6Cell.display } else { 'missing' }) + ', margin cells ' + $marginZero + '/' + $marginCells + ' zero, ' + $marginDisplayOk + '/' + $marginCells + ' display 0.0%')

    $s3Bs = Test-BalanceZeroForFile -File $s3File
    Add-Check -Name 'Stress 3: Balance Sheet Check stays 0 all 7 years' -Passed $s3Bs.Ok -Detail $s3Bs.Detail

    # ------------------------------------------------------------------
    # Committed workbook must be byte-identical after all stress tests
    # ------------------------------------------------------------------
    $finalHash = Get-FileSha256 -Path $script:Workbook
    Add-Check -Name 'Committed demo workbook unchanged (SHA-256)' -Passed ($finalHash -ceq $originalHash) -Detail $originalHash.Substring(0, 16)

    # ------------------------------------------------------------------
    # Report
    # ------------------------------------------------------------------
    Write-Host ''
    Write-Host '=== HEMOGRID ACME 3-STATEMENT + DCF VERIFICATION ===' -ForegroundColor Cyan
    Write-Host ('Workbook: ' + $script:Workbook)
    Write-Host ''
    Write-Host '--- FILE & WORKLOAD METRICS ---'
    Write-Host ('  Sheets               : ' + $sheets)
    Write-Host ('  Populated cells      : ' + $cells.ToString('N0', $inv))
    Write-Host ('  Formulas             : ' + $formulas.ToString('N0', $inv))
    Write-Host ('  Raw size             : ' + $rawLength.ToString('N0', $inv) + ' bytes (' + $rawKb.ToString('0.0', $inv) + ' KB)')
    Write-Host ('  Gzipped size         : ' + $gzipLength.ToString('N0', $inv) + ' bytes (' + $gzipKb.ToString('0.0', $inv) + ' KB)')
    Write-Host ('  Cold check load time : ' + $coldMs.ToString('0.0', $inv) + ' ms')
    Write-Host '  Per-sheet populated cells / formulas / errors:'
    foreach ($row in $sheetRows) {
        Write-Host ('    ' + $row.Sheet.PadRight(18) + ' cells=' + ([string]$row.Cells).PadLeft(4) + '  formulas=' + ([string]$row.Formulas).PadLeft(4) + '  errors=' + $row.Errors)
    }
    Write-Host ''
    Write-Host '--- KEY FINANCIAL METRICS (BASELINE) ---'
    Write-Host ('  Balance Sheet Check (B28:H28) : ' + $bsBase.Detail)
    Write-Host ('  Implied Enterprise Value B21  : ' + $evDisplay + ' (' + $(if ($null -ne $evVal) { $evVal.ToString('0.00', $inv) } else { 'n/a' }) + ')')
    Write-Host ('  Implied Equity Value B24      : ' + $eqDisplay + ' (' + $(if ($null -ne $eqVal) { $eqVal.ToString('0.00', $inv) } else { 'n/a' }) + ')')
    Write-Host ('  Implied Share Price B26       : ' + $priceDisplay + ' (' + $(if ($null -ne $priceVal) { $priceVal.ToString('0.0000', $inv) } else { 'n/a' }) + ')')
    Write-Host ('  Sensitivity C30:G34           : ' + $sensCells.Count + ' cells, ' + $sensErrors + ' errors, min ' + $sensMinDisplay + ', max ' + $sensMaxDisplay)
    Write-Host ('  Explain IncomeStatement!B24   : ' + $isSteps.Count + ' steps, sheets=' + ($isSheetList -join ','))
    Write-Host ('  Explain DCF!B26               : ' + $dcfSteps.Count + ' steps, sheets=' + ($dcfSheetList.Count) + ' [' + ($dcfSheetList -join ',') + ']')
    Write-Host ''
    Write-Host '--- LIVE STRESS TEST RESULTS (TEMP COPIES) ---'
    Write-Host ('  Stress 1 Upside Growth (+2.0%): ' + $s1PriceDetail + ', BS Check=' + $(if ($s1Bs.Ok) { '0' } else { 'FAIL' }))
    Write-Host ('  Stress 2 Higher WACC (12.0%)  : ' + $s2PriceDetail + ', BS Check=' + $(if ($s2Bs.Ok) { '0' } else { 'FAIL' }))
    Write-Host ('  Stress 3 Zero-Revenue DIV()   : ' + $(if ($s3Errors -eq 0) { '0 errors' } else { ([string]$s3Errors + ' errors') }) + ', BS Check=' + $(if ($s3Bs.Ok) { '0' } else { 'FAIL' }))
    Write-Host ''
    Write-Host '--- VERIFICATION CHECKS ---'
    $nameWidth = 0
    foreach ($chk in $script:Checks) {
        if ($chk.Name.Length -gt $nameWidth) { $nameWidth = $chk.Name.Length }
    }
    if ($nameWidth -gt 58) { $nameWidth = 58 }
    $passedCount = 0
    $failedCount = 0
    foreach ($chk in $script:Checks) {
        $status = 'FAIL'
        if ($chk.Passed) { $status = 'PASS'; $passedCount += 1 } else { $failedCount += 1 }
        $displayName = $chk.Name
        if ($displayName.Length -gt $nameWidth) { $displayName = $displayName.Substring(0, $nameWidth) }
        $line = '  ' + $status.PadRight(5) + ' ' + $displayName.PadRight($nameWidth) + '  ' + $chk.Detail
        if ($chk.Passed) {
            Write-Host $line -ForegroundColor Green
        } else {
            Write-Host $line -ForegroundColor Red
        }
    }
    Write-Host ''
    $totalChecks = $passedCount + $failedCount
    if ($failedCount -eq 0) {
        Write-Host ('RESULT: PASS (' + $passedCount + '/' + $totalChecks + ' checks passed)') -ForegroundColor Green
    } else {
        Write-Host ('RESULT: FAIL (' + $passedCount + '/' + $totalChecks + ' checks passed, ' + $failedCount + ' failed)') -ForegroundColor Red
    }

    if ($failedCount -gt 0) { exit 1 }
    exit 0
} finally {
    if (Test-Path -LiteralPath $tempRoot) {
        try { Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue } catch { }
    }
}
