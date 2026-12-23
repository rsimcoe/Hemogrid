# Task P1A: Formula Lexer, Parser, AST & Reference Translator

## Objective
Implement `src/formula/` to lex, parse, and translate Excel-compatible formulas using only `src/model/`.

## Allowed Files
- `src/formula/**`
- `tests/formula_test.*`
- `HANDOFF_LOG.md`

## Requirements
1. **Lexer:** Tokenize `=`, numbers (integers and decimals), double-quoted strings (with `""` escaped quote inside formulas), booleans (`TRUE`/`FALSE`), A1/absolute references (`A1`, `$A1`, `A$1`, `$A$1`), range operator `:`, identifiers (function names), operators (`+`, `-`, `*`, `/`, `&`, `=`, `<>`, `<`, `<=`, `>`, `>=`), parentheses, and commas.
2. **Data-Only AST (From `src/model/`):** Build and return the frozen `UnaryOp`, `BinaryOp`, and `Expr` types defined in `src/model/` (`docs/CONTRACTS.md` Section 1)—do NOT redefine duplicate AST types in `src/formula/`.
3. **Parser with Explicit Depth Limit:** Enforce a max nesting depth (e.g., `MAX_AST_DEPTH = 64`) to prevent unbounded call-stack recursion. Return structured `Diagnostic` with span/location on syntax errors—never panic.
4. **Reference Extraction:** Provide `extract_refs(ast) -> (List<CellAddr>, List<Range>)` for `src/deps/`.
5. **Reference Translator (Copy/Paste):** Provide `translate_formula(source: &str, d_col: i32, d_row: i32) -> Result<String, Diagnostic>`:
   - Shift relative `col`/`row` by `d_col`/`d_row`; keep `abs_col`/`abs_row` (`$`) fixed.
   - If a shifted reference goes out of bounds (`< 0`), replace it with `#REF!`.

## Acceptance Criteria
- Unit tests cover operator precedence, unary minus, nested calls, string concatenation (`&`), comparison ops, syntax error diagnostics, depth-limit rejection, and copy/paste translation for relative, mixed (`$A1`, `A$1`), and absolute (`$A$1`) references.
- Zero dependencies outside `src/model/`.
- Append handoff entry to `HANDOFF_LOG.md`.
