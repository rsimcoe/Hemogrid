# Task P1D: `.hemo 1` Codec, CSV Interchange & TSV Clipboard

## Objective
Implement `src/codec/` for parsing and canonically serializing `.hemo 1` workbooks, plus CSV import/export and TSV clipboard formatting.

## Allowed Files
- `src/codec/**`
- `tests/codec_test.*`
- `tests/conformance/hemo_roundtrip_test.*`
- `HANDOFF_LOG.md`

## Requirements
1. **`.hemo 1` Parser (`parse_hemo(text: &str) -> Result<Workbook, List<Diagnostic>>`):**
   - Strictly enforce `docs/CONTRACTS.md` Section 2.
   - Accept declarations in any order after `hemo 1` and `sheet "<name>"`.
   - Reject unknown schema versions (`hemo 2`), unknown declaration keywords, and malformed escapes with line-numbered `Diagnostic`s.
2. **`.hemo 1` Canonical Writer (`write_hemo(wb: &Workbook) -> String`):**
   - Emit deterministic output in the exact canonical order specified in `docs/CONTRACTS.md` Section 2.
   - Omit empty cells. Never write computed values.
   - Preserve formula strings and literal inputs verbatim.
3. **CSV Interchange:**
   - `import_csv(text: &str) -> Result<Workbook, Diagnostic>`: RFC-4180 CSV into `Text` / `Number` / `Bool` cells (values only, no formulas).
   - `export_csv(sheet: &Sheet, values: &Map<CellAddr, Value>) -> String`: export evaluated display values as RFC-4180 CSV.
4. **TSV Clipboard:**
   - `parse_tsv(text: &str) -> List<List<String>>` and `format_tsv(grid: &List<List<String>>) -> String`.

## Acceptance Criteria
- Round-trip tests confirm `parse_hemo(write_hemo(wb)) == wb` and canonicalization of out-of-order inputs produces byte-identical output.
- Negative tests confirm `hemo 2`, unknown declarations, and broken quotes fail loudly with accurate line numbers.
- CSV/TSV tests cover quoted commas, embedded quotes, and multiline fields.
- Zero dependencies outside `src/model/`.
- Append handoff entry to `HANDOFF_LOG.md`.
