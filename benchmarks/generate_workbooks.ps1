param(
    [double]$Scale = 1.0,
    [string]$OutDir = ''
)

# Deterministically generates the four Hemogrid benchmark workbooks (W1-W4)
# under benchmarks/workbooks/ as valid `hemo 1` files (UTF-8 no BOM, LF lines).
# Windows PowerShell 5.1 compatible.

$ErrorActionPreference = 'Stop'

if ($Scale -le 0) { throw "Scale must be greater than 0 (got $Scale)." }

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if ([string]::IsNullOrEmpty($OutDir)) {
    $OutDir = Join-Path $scriptDir 'workbooks'
}
if (-not (Test-Path -LiteralPath $OutDir -PathType Container)) {
    New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
}
elseif (-not [System.IO.Path]::IsPathRooted($OutDir)) {
    $OutDir = [System.IO.Path]::GetFullPath($OutDir)
}

$inv = [System.Globalization.CultureInfo]::InvariantCulture

function Get-ColLetters([int]$index) {
    $s = ''
    $n = $index
    while ($true) {
        $rem = $n % 26
        $s = [string][char](65 + $rem) + $s
        $n = [int][Math]::Floor($n / 26) - 1
        if ($n -lt 0) { break }
    }
    return $s
}

function New-HemoWriter([string]$path) {
    $enc = New-Object System.Text.UTF8Encoding($false)
    $fs = New-Object System.IO.FileStream($path, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::Read, 65536)
    $sw = New-Object System.IO.StreamWriter($fs, $enc, 65536)
    $sw.NewLine = "`n"
    return $sw
}

function Close-HemoWriter([System.IO.StreamWriter]$sw) {
    $sw.Flush()
    $sw.Dispose()
}

function Write-CellText([System.IO.StreamWriter]$sw, [string]$addr, [string]$text) {
    $sw.WriteLine($addr + ': text "' + $text + '"')
}

function Write-CellNumber([System.IO.StreamWriter]$sw, [string]$addr, [double]$value) {
    $sw.WriteLine($addr + ': number ' + $value.ToString('0.####', $inv))
}

function Write-CellFormula([System.IO.StreamWriter]$sw, [string]$addr, [string]$formula) {
    $escaped = $formula.Replace('\', '\\').Replace('"', '\"')
    $sw.WriteLine($addr + ': formula "' + $escaped + '"')
}

function Write-ColFormatRange([System.IO.StreamWriter]$sw, [int]$r, [string]$firstCol, [string]$lastCol, [string]$token) {
    $sw.WriteLine('format ' + $firstCol + $r + ':' + $lastCol + $r + ' ' + $token)
}

# ---------------------------------------------------------------------------
# W1: small 12-month financial model (~1,000 cells, ~350 formulas, 3 sheets)
# ---------------------------------------------------------------------------
function Write-W1([string]$path) {
    $sw = New-HemoWriter $path
    try {
        $sw.WriteLine('hemo 1')

        # --- Assumptions ---
        $sw.WriteLine('sheet "Assumptions"')
        $sw.WriteLine('')
        Write-CellText $sw 'A1' 'Assumption'
        Write-CellText $sw 'B1' 'Value'
        Write-CellText $sw 'C1' 'Note'
        for ($i = 0; $i -lt 120; $i++) {
            $r = 2 + $i
            $n = $i + 1
            Write-CellText $sw ('A' + $r) ('Assumption ' + $n.ToString('000'))
            if ($i -lt 12) {
                $val = 0.01 + 0.001 * $i
            }
            else {
                $val = 100 + 7.5 * $i
            }
            Write-CellNumber $sw ('B' + $r) $val
            Write-CellText $sw ('C' + $r) ('Driver ' + $n.ToString('000'))
        }

        $assumptionKpis = @(
            @('Avg growth rate', '=AVERAGE(B2:B13)', 'percent'),
            @('Total base', '=SUM(B14:B121)', 'currency'),
            @('Max driver', '=MAX(B14:B121)', 'number'),
            @('Min driver', '=MIN(B14:B121)', 'number'),
            @('Driver count', '=COUNT(B14:B121)', 'number'),
            @('Annual growth', '=ROUND(B123*12,4)', 'percent'),
            @('Double avg', '=ROUND(AVERAGE(B2:B13)*2,4)', 'number'),
            @('Above threshold', '=SUMIF(B14:B121,">1000")', 'number'),
            @('Threshold count', '=COUNTIF(B14:B121,">1000")', 'number'),
            @('Growth text', '=CONCAT(A2," growth")', 'general')
        )
        for ($i = 0; $i -lt $assumptionKpis.Count; $i++) {
            $r = 123 + $i
            Write-CellText $sw ('A' + $r) $assumptionKpis[$i][0]
            Write-CellFormula $sw ('B' + $r) $assumptionKpis[$i][1]
            if ($assumptionKpis[$i][2] -ne 'general') {
                $sw.WriteLine('format B' + $r + ' ' + $assumptionKpis[$i][2])
            }
        }
        $sw.WriteLine('format B2:B13 percent')
        $sw.WriteLine('format B14:B121 currency')
        $sw.WriteLine('width A 24')
        $sw.WriteLine('width B 14')
        $sw.WriteLine('width C 18')

        # --- Revenue ---
        $sw.WriteLine('sheet "Revenue"')
        $sw.WriteLine('')
        Write-CellText $sw 'A1' 'Line Item'
        for ($m = 0; $m -lt 12; $m++) {
            Write-CellText $sw ((Get-ColLetters (1 + $m)) + '1') ('M' + ($m + 1).ToString('00'))
        }
        for ($i = 0; $i -lt 40; $i++) {
            $r = 2 + $i
            $n = $i + 1
            Write-CellText $sw ('A' + $r) ('Revenue Line ' + $n.ToString('00'))
            if ($i -lt 24) {
                $assumpRow = 14 + $i * 2
                Write-CellFormula $sw ('B' + $r) ('=ROUND(Assumptions!B' + $assumpRow + '*Assumptions!$B$2,2)')
                for ($c = 2; $c -le 12; $c++) {
                    $col = Get-ColLetters $c
                    $prev = Get-ColLetters ($c - 1)
                    Write-CellFormula $sw ($col + $r) ('=ROUND(' + $prev + $r + '*(1+Assumptions!$B$3),2)')
                }
            }
            else {
                for ($c = 1; $c -le 12; $c++) {
                    $col = Get-ColLetters $c
                    $val = 50 + (($r * 7 + $c * 11) % 200) + 0.5
                    Write-CellNumber $sw ($col + $r) $val
                }
            }
        }
        $sw.WriteLine('format B2:M25 currency')
        $sw.WriteLine('width A 20')
        for ($c = 1; $c -le 12; $c++) {
            $sw.WriteLine('width ' + (Get-ColLetters $c) + ' 12')
        }

        # --- Summary ---
        $sw.WriteLine('sheet "Summary"')
        $sw.WriteLine('')
        Write-CellText $sw 'A1' 'Month'
        Write-CellText $sw 'B1' 'Revenue'
        Write-CellText $sw 'C1' 'Growth'
        Write-CellText $sw 'D1' 'Cumulative'
        Write-CellText $sw 'E1' 'Status'
        for ($m = 0; $m -lt 12; $m++) {
            $r = 2 + $m
            $label = 'M' + ($m + 1).ToString('00')
            Write-CellText $sw ('A' + $r) $label
            $revCol = Get-ColLetters (1 + $m)
            Write-CellFormula $sw ('B' + $r) ('=SUM(Revenue!' + $revCol + '2:' + $revCol + '41)')
            if ($m -eq 0) {
                Write-CellFormula $sw ('C' + $r) '=ROUND(B2/100000,4)'
                Write-CellFormula $sw ('D' + $r) '=B2'
            }
            else {
                Write-CellFormula $sw ('C' + $r) ('=IF(B' + ($r - 1) + '=0,0,ROUND((B' + $r + '-B' + ($r - 1) + ')/B' + ($r - 1) + ',4))')
                Write-CellFormula $sw ('D' + $r) ('=D' + ($r - 1) + '+B' + $r)
            }
            Write-CellFormula $sw ('E' + $r) ('=IF(B' + $r + '>0,"OK","LOW")')
        }
        $sw.WriteLine('format B2:B13 currency')
        $sw.WriteLine('format C2:C13 percent')
        $sw.WriteLine('format D2:D13 currency')

        Write-CellText $sw 'A15' 'KPI'
        Write-CellText $sw 'B15' 'Value'
        $summaryKpis = @(
            @('Total revenue', '=SUM(B2:B13)', 'currency'),
            @('Average revenue', '=AVERAGE(B2:B13)', 'currency'),
            @('Max revenue', '=MAX(B2:B13)', 'currency'),
            @('Min revenue', '=MIN(B2:B13)', 'currency'),
            @('Month count', '=COUNT(B2:B13)', 'number'),
            @('Month labels', '=COUNTA(A2:A13)', 'number'),
            @('Rounded total', '=ROUND(B16,0)', 'general'),
            @('Safe divide', '=IFERROR(B16/0,0)', 'general'),
            @('Positive months', '=COUNTIF(B2:B13,">0")', 'number'),
            @('Top month', '=VLOOKUP("M03",A2:B13,2,FALSE)', 'currency')
        )
        for ($i = 0; $i -lt $summaryKpis.Count; $i++) {
            $r = 16 + $i
            Write-CellText $sw ('A' + $r) $summaryKpis[$i][0]
            Write-CellFormula $sw ('B' + $r) $summaryKpis[$i][1]
            if ($summaryKpis[$i][2] -ne 'general') {
                $sw.WriteLine('format B' + $r + ' ' + $summaryKpis[$i][2])
            }
        }
        $sw.WriteLine('width A 20')
        $sw.WriteLine('width B 16')
        $sw.WriteLine('width C 12')
        $sw.WriteLine('width D 14')
        $sw.WriteLine('width E 10')
    }
    finally {
        Close-HemoWriter $sw
    }
}

# ---------------------------------------------------------------------------
# W2: medium model (~10,000 cells, ~2,500 formulas, 4 sheets)
# ---------------------------------------------------------------------------
function Write-W2([string]$path) {
    $sw = New-HemoWriter $path
    try {
        $sw.WriteLine('hemo 1')

        # --- Assumptions: 300 rows x 4 columns = 1,200 cells ---
        $sw.WriteLine('sheet "Assumptions"')
        $sw.WriteLine('')
        Write-CellText $sw 'A1' 'Key'
        Write-CellText $sw 'B1' 'Value'
        Write-CellText $sw 'C1' 'Category'
        Write-CellText $sw 'D1' 'Weight'
        for ($i = 0; $i -lt 300; $i++) {
            $r = 2 + $i
            $n = $i + 1
            Write-CellText $sw ('A' + $r) ('Assumption ' + $n.ToString('000'))
            if ($i -lt 30) {
                $bVal = 0.01 + 0.001 * $i
            }
            else {
                $bVal = 50 + (($i * 13) % 500) + (($i % 4) * 0.25)
            }
            Write-CellNumber $sw ('B' + $r) $bVal
            Write-CellText $sw ('C' + $r) ('Cat' + ((($i % 20) + 1).ToString('00')))
            $dVal = 0.01 + (($i * 7) % 100) / 100.0
            Write-CellNumber $sw ('D' + $r) $dVal
        }
        for ($i = 0; $i -lt 30; $i++) {
            $sw.WriteLine('format B' + (2 + $i) + ' percent')
        }
        $sw.WriteLine('width A 20')
        $sw.WriteLine('width B 14')
        $sw.WriteLine('width C 14')
        $sw.WriteLine('width D 12')

        # --- Drivers: 100 rows x 13 columns = 1,300 cells; 1,200 formulas ---
        $sw.WriteLine('sheet "Drivers"')
        $sw.WriteLine('')
        Write-CellText $sw 'A1' 'Driver'
        for ($m = 0; $m -lt 12; $m++) {
            Write-CellText $sw ((Get-ColLetters (1 + $m)) + '1') ('M' + ($m + 1).ToString('00'))
        }
        for ($i = 0; $i -lt 100; $i++) {
            $r = 2 + $i
            Write-CellText $sw ('A' + $r) ('Driver ' + ($i + 1).ToString('000'))
            $assumpRow = 14 + ($i % 100)
            Write-CellFormula $sw ('B' + $r) ('=ROUND(Assumptions!B' + $assumpRow + '*Assumptions!B2,4)')
            for ($c = 2; $c -le 12; $c++) {
                $col = Get-ColLetters $c
                $prev = Get-ColLetters ($c - 1)
                Write-CellFormula $sw ($col + $r) ('=ROUND(' + $prev + $r + '*(1+Assumptions!$B$3),4)')
            }
        }
        $sw.WriteLine('width A 18')
        for ($c = 1; $c -le 12; $c++) {
            $sw.WriteLine('width ' + (Get-ColLetters $c) + ' 12')
        }

        # --- PnL: 500 rows x 13 columns = 6,500 cells; 768 formulas + literals ---
        $sw.WriteLine('sheet "PnL"')
        $sw.WriteLine('')
        Write-CellText $sw 'A1' 'Account'
        for ($m = 0; $m -lt 12; $m++) {
            Write-CellText $sw ((Get-ColLetters (1 + $m)) + '1') ('M' + ($m + 1).ToString('00'))
        }
        for ($i = 0; $i -lt 500; $i++) {
            $r = 2 + $i
            Write-CellText $sw ('A' + $r) ('Account ' + ($i + 1).ToString('000'))
            if ($i -lt 64) {
                for ($c = 1; $c -le 12; $c++) {
                    $col = Get-ColLetters $c
                    $driverRow = 2 + (($r * 7 + $c * 3) % 100)
                    $assumpRow = 2 + (($r * 5 + $c * 11) % 300)
                    Write-CellFormula $sw ($col + $r) ('=ROUND(Drivers!' + $col + $driverRow + '*Assumptions!$D$' + $assumpRow + ',2)')
                }
            }
            else {
                for ($c = 1; $c -le 12; $c++) {
                    $col = Get-ColLetters $c
                    $val = 100 + (($r * 17 + $c * 31) % 400) + (($r + $c) % 4) * 0.25
                    Write-CellNumber $sw ($col + $r) $val
                }
            }
        }
        # Per-cell currency formatting over the formula block (768 declarations).
        for ($r = 2; $r -le 65; $r++) {
            for ($c = 1; $c -le 12; $c++) {
                $sw.WriteLine('format ' + (Get-ColLetters $c) + $r + ' currency')
            }
        }
        $sw.WriteLine('width A 18')
        for ($c = 1; $c -le 12; $c++) {
            $sw.WriteLine('width ' + (Get-ColLetters $c) + ' 13')
        }

        # --- Rollup: 550 rows x 2 columns = 1,100 cells; 504 range + 46 lookup formulas ---
        $sw.WriteLine('sheet "Rollup"')
        $sw.WriteLine('')
        Write-CellText $sw 'A1' 'Metric'
        Write-CellText $sw 'B1' 'Value'
        for ($idx = 0; $idx -lt 550; $idx++) {
            $r = 2 + $idx
            Write-CellText $sw ('A' + $r) ('Rollup ' + ($idx + 1).ToString('000'))
            $col = Get-ColLetters (1 + ($idx % 12))
            if (($idx % 12) -eq 0) {
                $keyNum = 1 + (($idx * 3) % 300)
                Write-CellFormula $sw ('B' + $r) ('=VLOOKUP("Assumption ' + $keyNum.ToString('000') + '",Assumptions!A2:D301,2,FALSE)')
            }
            else {
                switch ($idx % 6) {
                    0 { $f = '=SUM(PnL!' + $col + '2:' + $col + '501)' }
                    1 { $f = '=AVERAGE(PnL!' + $col + '2:' + $col + '501)' }
                    2 { $f = '=SUMIF(PnL!' + $col + '2:' + $col + '501,">500")' }
                    3 { $f = '=COUNTIF(PnL!' + $col + '2:' + $col + '501,">500")' }
                    4 { $f = '=SUMIF(PnL!A2:A501,"Account 1*",PnL!' + $col + '2:' + $col + '501)' }
                    default { $f = '=COUNT(PnL!' + $col + '2:' + $col + '501)' }
                }
                Write-CellFormula $sw ('B' + $r) $f
            }
        }
        $sw.WriteLine('format B2:B551 currency')
        $sw.WriteLine('width A 18')
        $sw.WriteLine('width B 16')
    }
    finally {
        Close-HemoWriter $sw
    }
}

# ---------------------------------------------------------------------------
# W3: large dataset (25,000 rows x 4 columns = 100,000 cells + 250 rollups)
# ---------------------------------------------------------------------------
function Write-W3([string]$path, [double]$scale) {
    $rows = [int][Math]::Round(25000 * $scale)
    if ($rows -lt 1) { $rows = 1 }
    $lastRow = $rows + 1

    $sw = New-HemoWriter $path
    try {
        $sw.WriteLine('hemo 1')

        $sw.WriteLine('sheet "Data"')
        $sw.WriteLine('')
        Write-CellText $sw 'A1' 'Category'
        Write-CellText $sw 'B1' 'Qty'
        Write-CellText $sw 'C1' 'Price'
        Write-CellText $sw 'D1' 'Total'
        for ($i = 0; $i -lt $rows; $i++) {
            $r = 2 + $i
            $cat = 'Cat' + ((($i % 20) + 1).ToString('00'))
            $qty = (($r * 7) % 100) + 1
            $price = 10 + (($r * 13) % 90)
            $rs = [string]$r
            $sw.WriteLine('A' + $rs + ': text "' + $cat + '"')
            $sw.WriteLine('B' + $rs + ': number ' + $qty)
            $sw.WriteLine('C' + $rs + ': number ' + $price)
            $sw.WriteLine('D' + $rs + ': formula "=B' + $rs + '*C' + $rs + '"')
        }
        $sw.WriteLine('width A 14')
        $sw.WriteLine('width B 12')
        $sw.WriteLine('width C 12')
        $sw.WriteLine('width D 14')

        $sw.WriteLine('sheet "Summary"')
        $sw.WriteLine('')
        Write-CellText $sw 'A1' 'Metric'
        Write-CellText $sw 'B1' 'Value'
        $last = [string]$lastRow
        for ($idx = 0; $idx -lt 250; $idx++) {
            $r = 2 + $idx
            Write-CellText $sw ('A' + $r) ('Rollup ' + ($idx + 1).ToString('000'))
            switch ($idx % 7) {
                0 { $f = '=SUM(Data!D2:D' + $last + ')' }
                1 { $f = '=AVERAGE(Data!B2:B' + $last + ')' }
                2 {
                    $cat = 'Cat' + ((($idx % 20) + 1).ToString('00'))
                    $f = '=SUMIF(Data!A2:A' + $last + ',"' + $cat + '",Data!D2:D' + $last + ')'
                }
                3 { $f = '=COUNTIF(Data!A2:A' + $last + ',"Cat0*")' }
                4 { $f = '=SUMIF(Data!D2:D' + $last + ',">500")' }
                5 { $f = '=COUNT(Data!B2:B' + $last + ')' }
                default { $f = '=COUNTA(Data!A2:A' + $last + ')' }
            }
            Write-CellFormula $sw ('B' + $r) $f
        }
        $sw.WriteLine('width A 18')
        $sw.WriteLine('width B 16')
    }
    finally {
        Close-HemoWriter $sw
    }
}

# ---------------------------------------------------------------------------
# W4: deep dependency chain (5,000 formula chain + 200 range subscriptions)
# ---------------------------------------------------------------------------
function Write-W4([string]$path) {
    $sw = New-HemoWriter $path
    try {
        $sw.WriteLine('hemo 1')
        $sw.WriteLine('sheet "Sheet1"')
        $sw.WriteLine('')
        $sw.WriteLine('A1: number 1')
        for ($r = 2; $r -le 5001; $r++) {
            $sw.WriteLine('A' + $r + ': formula "=A' + ($r - 1) + '+1"')
        }
        for ($r = 1; $r -le 200; $r++) {
            $sw.WriteLine('B' + $r + ': formula "=SUM(A1:A5001)"')
        }
        $sw.WriteLine('width A 12')
        $sw.WriteLine('width B 14')
    }
    finally {
        Close-HemoWriter $sw
    }
}

$swTotal = [System.Diagnostics.Stopwatch]::StartNew()

$w1 = Join-Path $OutDir 'w1_small_model.hemo'
$w2 = Join-Path $OutDir 'w2_medium_model.hemo'
$w3 = Join-Path $OutDir 'w3_large_dataset.hemo'
$w4 = Join-Path $OutDir 'w4_deep_chain.hemo'

$t = [System.Diagnostics.Stopwatch]::StartNew()
Write-W1 $w1
$t.Stop()
Write-Host ('Generated ' + [System.IO.Path]::GetFileName($w1) + ' (' + (Get-Item -LiteralPath $w1).Length + ' bytes, ' + $t.ElapsedMilliseconds + ' ms)')

$t = [System.Diagnostics.Stopwatch]::StartNew()
Write-W2 $w2
$t.Stop()
Write-Host ('Generated ' + [System.IO.Path]::GetFileName($w2) + ' (' + (Get-Item -LiteralPath $w2).Length + ' bytes, ' + $t.ElapsedMilliseconds + ' ms)')

$t = [System.Diagnostics.Stopwatch]::StartNew()
Write-W3 $w3 $Scale
$t.Stop()
Write-Host ('Generated ' + [System.IO.Path]::GetFileName($w3) + ' (' + (Get-Item -LiteralPath $w3).Length + ' bytes, ' + $t.ElapsedMilliseconds + ' ms, scale=' + $Scale + ')')

$t = [System.Diagnostics.Stopwatch]::StartNew()
Write-W4 $w4
$t.Stop()
Write-Host ('Generated ' + [System.IO.Path]::GetFileName($w4) + ' (' + (Get-Item -LiteralPath $w4).Length + ' bytes, ' + $t.ElapsedMilliseconds + ' ms)')

$swTotal.Stop()
Write-Host ('All workbooks generated in ' + $swTotal.ElapsedMilliseconds + ' ms under ' + $OutDir)
exit 0
