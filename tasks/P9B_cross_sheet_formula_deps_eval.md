# Task P9B: Cross-Sheet Formula Parsing, Dependency Graph & Evaluator

## Objective
Implement cross-sheet reference support (`Sheet2!A1`, `'Q1 Budget'!B2:B10`, `'Bob''s Sheet'!$A$1`) across `src/formula/`, `src/deps/`, and `src/eval/`, building on the `Expr.SheetCellRef` and `Expr.SheetRangeRef` AST nodes added in P9A.

## Prerequisites
- Task `P9A` completed (`Expr.SheetCellRef` and `Expr.SheetRangeRef` exist in `src/model/ast.blood`).

## Allowed Files
- `src/formula/formula.blood`
- `src/deps/deps.blood`
- `src/eval/eval.blood`
- `src/eval/coerce.blood`
- `src/eval/functions.blood`
- `tests/formula_test.blood`
- `tests/deps_test.blood`
- `tests/eval_test.blood`
- `tests/conformance/functions_test.blood`
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/engine/`, `src/commands/`, `src/cli/`, or `src/ui/`.
*(Note: If adding a method to `eval.ValueLookup` requires an impl arm in `src/engine/engine.blood` for package-wide `blood.exe check` to pass, provide a minimal stub `get_sheet_value` in `EngineLookup` returning `Value.Error(.Ref)` and flag it in `HANDOFF_LOG.md` for P9C to wire up.)*

## Requirements

### 1. Formula Lexer, Parser, Extractor & Translator (`src/formula/formula.blood`)
- **Syntax supported:**
  - Unquoted sheet prefix: `<Ident>!<CellRef>` and `<Ident>!<CellRef>:<CellRef>` (e.g., `Sheet2!A1`, `Budget!$B$2:B10`, `Q1_2026!C3`).
  - Single-quoted sheet prefix: `'<name>'!<CellRef>` and `'<name>'!<CellRef>:<CellRef>` (e.g., `'Q1 Budget'!A1:B5`). Escaped single quote inside quoted sheet name uses doubled single quote `''` (e.g., `'Bob''s Sheet'!A1` unescapes to `Bob's Sheet`).
  - Unterminated single-quoted sheet name or missing `!` after single-quoted sheet name fails with `E_FORMULA_SYNTAX`.
  - `#REF!` after `Sheet!` (e.g., `Sheet2!#REF!` or `Sheet2!#REF!:B2`) parses cleanly as `Expr.Error(ErrorCode.Ref)` so translated out-of-bounds cross-sheet formulas re-parse cleanly.
- **AST production:**
  - Produce `Expr.SheetCellRef { sheet, cell }` and `Expr.SheetRangeRef { sheet, start, end }`.
  - Keep existing local `Expr.CellRef` / `Expr.RangeRef` behavior 100% unchanged.
- **Reference extraction:**
  - Keep existing `extract_refs(ast)` working for local refs, and add pure helper:
    - `SheetCellTarget { pub sheet: str, pub addr: model.CellAddr }`
    - `SheetRangeTarget { pub sheet: str, pub range: model.Range }`
    - `extract_all_refs(ast: model.Expr) -> (Vec<model.CellAddr>, Vec<model.Range>, Vec<SheetCellTarget>, Vec<SheetRangeTarget>)`
- **Reference translation (`translate_formula`):**
  - When translating a formula with `Sheet2!A1` or `'Q1 Budget'!$A1:B2`, preserve the exact sheet prefix (`Sheet2!` or `'Q1 Budget'!`) and shift relative coordinates by `(d_col, d_row)`, keeping `$` parts fixed and replacing out-of-bounds coordinates with `#REF!`.

### 2. Dependency Graph (`src/deps/deps.blood`)
- `DepGraph` already stores `CellKey { sheet, addr }` and `RangeSub { sheet, range, subscriber }`.
- Keep existing `set_dependencies(mut g, cell, direct_refs, range_refs)` untouched for backward compatibility.
- Add `set_sheet_dependencies(mut g: DepGraph, cell: model.CellKey, direct_keys: Vec<model.CellKey>, range_subs: Vec<(model.SheetId, model.Range)>)` that registers direct `CellKey` edges and `(SheetId, Range)` subscriptions across arbitrary sheets.
- Add `precedent_keys(g: DepGraph, cell: model.CellKey) -> (Vec<model.CellKey>, Vec<(model.SheetId, model.Range)>)` returning deterministic sorted cross-sheet precedents (keep existing `precedents` unchanged).
- Verify that `recalc_plan` detects cross-sheet cycles (e.g., `Sheet0!A1` -> `Sheet1!A1` -> `Sheet0!A1`) and propagates dirty changes across sheets cleanly in topological order.

### 3. Evaluator & Built-In Functions (`src/eval/`)
- **Value lookup (`src/eval/eval.blood`):**
  - Add `fn get_sheet_value(lookup: Self, sheet: str, addr: model.CellAddr) -> model.Value` to `ValueLookup`.
  - Implement it on `MapLookup` (returning `Value.Error(.Ref)` by default, or add `MultiSheetMapLookup { pub sheets: Map<str, Map<model.CellAddr, model.Value>>, pub active_sheet: str }` for unit tests!).
- **Range arguments (`EvalArg`):**
  - Extend `EvalArg` (e.g., add `SheetRange(str, model.Range)` or add `sheet: Option<str>` to range handling) so `eval_expr` evaluates `Expr.SheetCellRef` via `ctx.lookup.get_sheet_value(sheet, cell.addr)` and passes `Expr.SheetRangeRef` to functions without flattening the range.
- **Built-in functions (`src/eval/functions.blood`):**
  - Update range-consuming functions (`SUM`, `AVERAGE`, `MIN`, `MAX`, `COUNT`, `COUNTA`, `SUMIF`, `COUNTIF`, `VLOOKUP`, `AND`, `OR`, `CONCAT`, etc.) via one shared helper `eval_range_cell(ctx, sheet_opt, addr)` so every function works identically on local ranges and cross-sheet ranges!
  - Unknown sheet names return `#REF!` and propagate cleanly through operators and functions (and can be caught by `IFERROR`).

### 4. Hygiene
- Pure functions only (no host effects, I/O, clock, or stdio).
- No `"Excel"` naming anywhere.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped)
- `blood.exe build cli.main -o hemo.exe` -> exit 0
- New tests cover:
  - Lexing/parsing/translating `=Sheet2!A1`, `='Q1 Budget'!$B$2:C5`, `='Bob''s'!A1+1`, `=SUM(Sheet2!A1:A10)`, `=VLOOKUP(A1, 'Data Sheet'!A1:B10, 2, FALSE)`.
  - Cross-sheet `DepGraph` dirty propagation and cross-sheet circular dependency detection (`#CIRC!`).
  - Cross-sheet evaluation for arithmetic, `SUM`, `AVERAGE`, `SUMIF`, `COUNTIF`, `VLOOKUP`, `IFERROR(Missing!A1, 0)`, and unknown sheet -> `#REF!`.
- Append handoff entry to `HANDOFF_LOG.md`.
