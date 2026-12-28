# Task P21A: Binary Atomic File Write Effect & Pure-Blood OOXML `.xlsx` Exporter (`src/codec/xlsx.blood`)

## Objective
Build a **100% pure-Blood, zero-external-dependency, deterministic one-way `.grid -> .xlsx` exporter** (`codec.export_xlsx`) backed by a binary atomic write method on `effects.FileSystem`:
1. Add `write_bytes_atomic(path: str, data: Vec<u8>) -> Result<u64, model.Diagnostic>` to `effects.FileSystem` (`src/effects/fs.blood`) and `MockFs` (`src/effects/mock.blood`).
2. Create `src/codec/xlsx.blood` exporting `pub fn export_xlsx(wb: model.Workbook, values: Map<model.CellKey, model.Value>) -> Vec<u8>`:
   - Packages valid OOXML files into a standard PKZIP archive (method 0 `STORE`, IEEE CRC-32, fixed DOS timestamp for byte-deterministic output).
   - Writes **all sheets**, **live formulas** (`<f>`) WITH **pre-populated cached values** (`<v>`), **OOXML formula compatibility translations** (`XLOOKUP` -> `_xlfn.XLOOKUP`, `CONCAT` -> `_xlfn.CONCAT`, and Hemogrid's `DIV(a, b)` -> `IFERROR((a)/(b),0)` / `DIV(a, b, fb)` -> `IFERROR((a)/(b),fb)`), **full Phase 18 SEC/Wall Street styles** (`accounting`, `comma`, `currency`, `percent`, `date:*`, `bold`, `italic`, `fg`, `fill`, `align:center-across` -> `centerContinuous`, `indent`, `border:top|bottom|subtotal|total` -> `double` bottom underline!), and **column widths / row heights**.

## Prerequisites
- Phase 20 completed and verified (`blood.exe check`, `lint`, `test` all pass; `.grid` native extension active).

## Allowed Files
- `src/effects/fs.blood` (add `write_bytes_atomic` to `FileSystem` service, `RealFileSystem`, and free helper `effects.write_bytes_atomic`)
- `src/effects/mock.blood` (implement `write_bytes_atomic` on `MockFs` storing raw byte buffers alongside text files + read helper for tests)
- `src/codec/xlsx.blood` (new pure OOXML + ZIP-STORE `.xlsx` exporter in `namespace codec`)
- `tests/effects_test.blood` (test `write_bytes_atomic` on `MockFs`)
- `tests/codec_test.blood` (unit tests for `export_xlsx`: ZIP header/CRC/EOCD validity, XML escaping, formula translation `_xlfn.XLOOKUP`/`DIV->IFERROR`, style mapping `centerContinuous`/`double`/accounting, determinism)
- `tests/e2e/parity_test.blood` (ONLY if the exact `.blood` source-file count assertion needs bumping by +1 for adding `src/codec/xlsx.blood`; flag cleanly in `HANDOFF_LOG.md`)
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/eval/`, `src/engine/`, `src/commands/`, `src/cli/`, or `src/ui/`.

## Requirements

### 1. Binary Atomic Write Effect (`src/effects/fs.blood`, `src/effects/mock.blood`)
- Extend `pub service FileSystem` in `src/effects/fs.blood` with:
  ```blood
  /// Atomically write raw bytes to `path` and return the number of bytes written.
  fn write_bytes_atomic(path: str, data: Vec<u8>) -> Result<u64, model.Diagnostic>
  ```
- In `RealFileSystem`: write to a temp file in the same directory using `std.sys.Fs.write_bytes` (or equivalent Blood 0.0.19 byte-write stdlib call; check `src/effects/fs.blood`'s existing `write_atomic` implementation for the exact temp-file + rename pattern!) and rename atomically, returning `.Ok(data.len())` or `.Err(io_diag(...))`.
- Add free wrapper `pub fn write_bytes_atomic(path: str, data: Vec<u8>) -> Result<u64, model.Diagnostic> needs { FileSystem }`.
- In `MockFs` (`src/effects/mock.blood`): store binary writes in `binary_files: Map<str, Vec<u8>>` (with test helper `get_binary(state, path) -> Option<Vec<u8>>`) and also reflect `exists(path) == true` for binary paths.

### 2. Pure ZIP-STORE Packager (`src/codec/xlsx.blood`)
- Pure IEEE 802.3 CRC-32 (`0xEDB88320` polynomial, table-driven or clean bitwise loop).
- Build a valid PKZIP archive (`method = 0` STORE, `version = 20`, fixed DOS time `0x0000` / date `0x5421` = 2022-01-01 so output is 100% deterministic!):
  - Local file header (`PK\x03\x04`) + filename + raw UTF-8 bytes for each entry.
  - Central directory entry (`PK\x01\x02`) for each entry.
  - End of central directory record (`PK\x05\x06`).
- Required OOXML archive entries:
  1. `[Content_Types].xml`
  2. `_rels/.rels`
  3. `xl/workbook.xml`
  4. `xl/_rels/workbook.xml.rels`
  5. `xl/styles.xml`
  6. `xl/worksheets/sheet1.xml` .. `xl/worksheets/sheetN.xml` (one per sheet in `wb.sheets` order)

### 3. Pure OOXML Formula Compatibility Translator (`src/codec/xlsx.blood`)
- Strip leading `=` (OOXML `<f>` stores formulas without leading `=`).
- Parse with `formula.parse_formula(src)` (or token-walk with `formula.tokenize(src)`) to produce clean OOXML formula text:
  1. **Modern OOXML `_xlfn.` prefixes:** Rewrite function call identifiers `XLOOKUP(` -> `_xlfn.XLOOKUP(` and `CONCAT(` -> `_xlfn.CONCAT(` (case-insensitive match, never inside string literals!).
  2. **Hemogrid `DIV()` extension translation:** Rewrite `DIV(num, den)` -> `IFERROR((num)/(den),0)` and `DIV(num, den, fallback)` -> `IFERROR((num)/(den),fallback)` recursively (handling nested calls cleanly via AST serialization or balanced-paren rewriting!).
  3. **XML-escape** `<`, `>`, `&`, `"`, `'` in `<f>...</f>`.
  4. Note: If a formula contains `#CIRC!` (Hemogrid extension), map cached error string to `#REF!` or `#VALUE!` if needed (valid OOXML error codes are `#DIV/0!`, `#VALUE!`, `#REF!`, `#NAME?`, `#NUM!`, `#N/A`, `#NULL!`).

### 4. Full SEC & Wall Street `xl/styles.xml` Mapping (`src/codec/xlsx.blood`)
Map every `Style` in `wb.style_table` (`index 0..len-1` -> OOXML `cellXfs` index `s="i"`!):
- **Custom `numFmts` (starting at `numFmtId="164"`):**
  - `.General` -> built-in `numFmtId="0"`
  - `.Number(0)` -> `0`; `.Number(d)` -> `0.` + `d` zeros
  - `.Currency` -> `"$"#,##0.00;-"$"#,##0.00;"$"0.00` (or `$#,##0.00;-$#,##0.00;$0.00`)
  - `.Percent` -> built-in `numFmtId="10"` (`0.00%`)
  - `.PercentDec(0)` -> `0%`; `.PercentDec(d)` -> `0.` + `d` zeros + `%`
  - `.Accounting(0)` -> `"$"#,##0;("$"#,##0);"-"` ; `.Accounting(d)` -> `"$"#,##0.` + `d` zeros + `;("$"#,##0.` + `d` zeros + `);"-"`
  - `.Comma(0)` -> `#,##0;(#,##0);"-"` ; `.Comma(d)` -> `#,##0.` + `d` zeros + `;(#,##0.` + `d` zeros + `);"-"`
  - `.DateIso` -> `yyyy-mm-dd`
  - `.DateUs` -> `mm/dd/yyyy`
  - `.DateMy` -> `mmm-yy`
- **Fonts (`<fonts>`):**
  - Font 0: default `Calibri` / `Segoe UI` size 11 (`<name val="Calibri"/><sz val="11"/>`).
  - Per style: emit `<b/>` if `bold`, `<i/>` if `italic`, `<color rgb="FFRRGGBB"/>` if `fg` is `.Some("#RRGGBB")`.
- **Fills (`<fills>`):**
  - Fill 0 MUST be `<patternFill patternType="none"/>` and Fill 1 MUST be `<patternFill patternType="gray125"/>` (OOXML mandatory convention!).
  - Custom `fill: .Some("#RRGGBB")` starts at Fill 2+: `<patternFill patternType="solid"><fgColor rgb="FFRRGGBB"/></patternFill>`.
- **Borders (`<borders>`):**
  - Border 0: empty `<border><left/><right/><top/><bottom/><diagonal/></border>`.
  - `.Top`: `<top style="thin"><color auto="1"/></top>`
  - `.Bottom`: `<bottom style="thin"><color auto="1"/></bottom>`
  - `.Subtotal`: `<top style="thin"><color auto="1"/></top><bottom style="thin"><color auto="1"/></bottom>`
  - `.Total`: `<top style="thin"><color auto="1"/></top><bottom style="double"><color auto="1"/></bottom>` (**native double accounting underline!**)
- **Alignment (`<alignment>` inside `<xf>`):**
  - `.Left` -> `horizontal="left"`, `.Center` -> `horizontal="center"`, `.Right` -> `horizontal="right"`, `.CenterAcross` -> **`horizontal="centerContinuous"`** (native Center Across Selection, zero merged cells!).
  - `indent > 0` -> `indent="<indent>"`.

### 5. Worksheet XML (`xl/worksheets/sheetN.xml`)
- Emit `<cols>` for any `sheet.col_widths` entries (1-based `min`/`max`, `width="<w>"`, `customWidth="1"`).
- Emit `<sheetData>` rows sorted ascending by `row` (1-based `r`), and cells within each row sorted ascending by `col`:
  - Include every cell that has a non-empty `input` OR a non-default `style` (CRITICAL: empty styled cells like `B1:H1` in `format A1:H1 align:center-across` MUST be emitted with `s="<sid>"` so `centerContinuous` spans across them in desktop spreadsheets!).
  - Emit `ht="<h>" customHeight="1"` on `<row>` if `sheet.row_heights` has an entry.
  - Cell payloads:
    - Literal `.Text(s)` -> `<c r="A1" t="inlineStr" s="..."><is><t xml:space="preserve">...</t></is></c>`
    - Literal `.Number(n)` -> `<c r="B2" s="..."><v>...</v></c>`
    - Literal `.Bool(b)` -> `<c r="B2" t="b" s="..."><v>1|0</v></c>`
    - `.Formula(src)` -> emit `<f>translated_formula</f>` PLUS cached `<v>` from `values.lookup(CellKey { sheet, addr })`:
      - `.Number(n)` -> `<c r="..." s="..."><f>...</f><v>n</v></c>`
      - `.Text(s)` -> `<c r="..." t="str" s="..."><f>...</f><v>escaped</v></c>`
      - `.Bool(b)` -> `<c r="..." t="b" s="..."><f>...</f><v>1|0</v></c>`
      - `.Error(e)` -> `<c r="..." t="e" s="..."><f>...</f><v>e</v></c>`
      - `.Empty` -> `<c r="..." s="..."><f>...</f></c>`
    - Styled-only empty cell -> `<c r="..." s="..."/>`

### 6. Hygiene
- Pure `src/codec/xlsx.blood` (zero host effects, no file I/O).
- Strictly NO `"Excel"` naming and NO mouse/pointer references.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped)
- `powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1 -Release` -> exit 0
- Append handoff entry to `HANDOFF_LOG.md`.
