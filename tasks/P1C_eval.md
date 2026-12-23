# Task P1C: Formula Evaluator & MVP Function Registry

## Objective
Implement `src/eval/` to evaluate formula ASTs against a read-only cell-value lookup interface, with a table-driven registry of the ~25 MVP functions.

## Allowed Files
- `src/eval/**`
- `tests/eval_test.*`
- `tests/conformance/functions_test.*`
- `HANDOFF_LOG.md`

## Requirements
1. **Evaluation Interface:** Define a pure trait/callback `ValueLookup { get_value(CellAddr) -> Value }` so `src/eval/` has no direct dependency on `src/engine/`.
2. **Operators & Coercion:**
   - Arithmetic (`+`, `-`, `*`, `/`): IEEE-754 double, division by zero -> `#DIV/0!`, non-numeric text -> `#VALUE!`, empty coerces to `0.0`.
   - Text concatenation (`&`): coerces numbers/booleans/empty to string.
   - Comparisons (`=`, `<>`, `<`, `<=`, `>`, `>=`): return `Bool`.
   - Error propagation: any error operand propagates unless caught by `IFERROR`.
3. **Table-Driven Function Registry (Case-Insensitive Names):**
   Implement and register these 26 MVP functions:
   - **Aggregation (8):** `SUM`, `AVERAGE`, `MIN`, `MAX`, `COUNT`, `COUNTA`, `SUMIF`, `COUNTIF`
   - **Logic (5):** `IF`, `IFERROR`, `AND`, `OR`, `NOT`
   - **Arithmetic (4):** `ABS`, `ROUND`, `INT`, `MOD`
   - **Text (8):** `LEN`, `LEFT`, `RIGHT`, `MID`, `TRIM`, `CONCAT`, `UPPER`, `LOWER`
   - **Lookup (1):** `VLOOKUP` (exact-match `range_lookup = FALSE` required for MVP; return `#VALUE!` or explicit unsupported error if approximate match is requested)
4. **Unsupported Functions:** Unknown function names MUST return `Value::Error(ErrorCode::Name)` (`#NAME?`). Never silently approximate.

## Acceptance Criteria
- Conformance test suite covers every one of the 26 functions, including blank cells, range arguments, type coercion, error propagation, and `#NAME?` for unsupported functions.
- Zero dependencies outside `src/model/` (using the frozen `Expr` / `UnaryOp` / `BinaryOp` AST types defined in `src/model/`).
- Append handoff entry to `HANDOFF_LOG.md`.
