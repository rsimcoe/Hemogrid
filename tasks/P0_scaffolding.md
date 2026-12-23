# Task P0: Repository Scaffolding & Frozen Core Model

## Objective
Initialize the Blood project structure, build/test configuration, and implement the pure `src/model/` module matching `docs/CONTRACTS.md` Section 1.

## Allowed Files
- Project build/manifest files
- `src/model/**`
- `tests/model_test.*`
- `HANDOFF_LOG.md`

## Requirements
1. Set up the Blood package and test runner so `build` and `test` commands work cleanly from the repo root.
2. Implement all types in `docs/CONTRACTS.md` Section 1 inside `src/model/`:
   - `SheetId`, `StyleId`, `Col`, `Row`, `CellAddr`, `CellRef`, `CellKey`, `Range`
   - `CellInput`, `ErrorCode` (with display strings `#DIV/0!`, `#VALUE!`, `#REF!`, `#NAME?`, `#NUM!`, `#N/A`, `#CIRC!`), `Value`
   - `NumberFormat`, `Alignment`, `Style`, `Sheet`, `Workbook`
   - `PrimitiveMutation`, `Diagnostic`
   - Formula AST types (`UnaryOp`, `BinaryOp`, `Expr`) so `P1A` (`src/formula/`) and `P1C` (`src/eval/`) can run concurrently against the same frozen AST.
3. Implement A1 address helpers in `src/model/`:
   - `parse_cell_addr("B3") -> Result<CellAddr, Diagnostic>`
   - `format_cell_addr(CellAddr) -> String`
   - `parse_col("AA") -> Result<Col, Diagnostic>` and `format_col(Col) -> String`
   - `Range::normalize(a, b)`
4. Implement style interning on `Workbook`: `intern_style(&mut self, style: Style) -> StyleId`.
5. Keep `src/model/` 100% pure: no file I/O, no clock, no stdio, no closures.

## Acceptance Criteria
- Unit tests verify A1 round-trips (`A1`, `Z1`, `AA1`, `AZ100`, `XFD1048576`), invalid address rejection, range normalization, and style interning deduplication.
- Build and test suite pass with 0 warnings/failures.
- Append handoff entry to `HANDOFF_LOG.md`.
