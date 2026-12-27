# Task P15A: Exponentiation (`^` / `Pow`) Operator & Multi-Criteria / Math Functions

## Objective
Add the exponentiation operator (`^`) to Hemogrid's formula AST, lexer, parser, and evaluator, and implement the first batch of financial-analyst math and multi-criteria functions in `src/eval/functions.blood`:
- **`^` (`BinaryOp.Pow`)** and **`POWER(base, exponent)`**
- **`SUMIFS(sum_range, criteria_range1, criteria1, ...)`**
- **`COUNTIFS(criteria_range1, criteria1, ...)`**
- **`AVERAGEIF(range, criteria, [average_range])`**
- **`AVERAGEIFS(average_range, criteria_range1, criteria1, ...)`**
- **`SUMPRODUCT(array1, [array2, ...])`**
- **`ROUNDUP(number, num_digits)`** and **`ROUNDDOWN(number, num_digits)`**

## Prerequisites
- Phase 14 (`P14A`–`P14C`) completed and verified (`blood.exe check`, `lint`, `test` all pass).

## Allowed Files
- `docs/CONTRACTS.md` (§1 `BinaryOp`: add `Pow`)
- `src/model/ast.blood` (add `Pow` to `BinaryOp`)
- `src/formula/formula.blood` (lex `^` as `TokenKind.Caret`, parse `parse_pow` between `parse_mul` and `parse_unary`)
- `src/eval/eval.blood` (evaluate `BinaryOp.Pow`)
- `src/eval/functions.blood` (register and implement the 8 new functions)
- `tests/formula_test.blood`
- `tests/eval_test.blood`
- `tests/conformance/functions_test.blood`
- `tests/cli_test.blood` (ONLY if an exact hardcoded function count like `26` exists in a test — update to use `eval.function_count()` or new count)
- `HANDOFF_LOG.md`

Do NOT modify `src/deps/`, `src/codec/`, `src/engine/`, `src/commands/`, `src/cli/`, `src/effects/`, or `src/ui/`.

## Requirements

### 1. Contract & AST Update (`docs/CONTRACTS.md`, `src/model/ast.blood`)
- Add `Pow` to `pub enum BinaryOp` in `src/model/ast.blood` and update `docs/CONTRACTS.md` §1 `BinaryOp` list.

### 2. Lexer & Parser for `^` (`src/formula/formula.blood`)
- Add `Caret` to `TokenKind` and lex `'^'` in `tokenize`.
- Add `parse_pow(mut p, depth)` between `parse_mul` and `parse_unary`:
  - Precedence: `parse_mul` calls `parse_pow`; `parse_pow` calls `parse_unary` on both sides and loops left-associatively on `.Caret` (`a^b^c` -> `(a^b)^c`).
  - Because `parse_unary` binds tighter than `parse_pow`, spreadsheet precedence holds:
    - `-2^2` parses as `(-2)^2 == 4`
    - `2^-3` parses as `2^(-3) == 0.125`
    - `0 - 2^2` parses as `0 - (2^2) == -4`
    - `(1 + B1)^5` parses as `(1 + B1)^5`
- Verify `translate_formula` preserves `^` untouched while shifting references.

### 3. Evaluator for `BinaryOp.Pow` (`src/eval/eval.blood`)
- Coerce both operands with `to_number` (propagating errors left-to-right).
- Compute `std.f64.pow(base, exp)` (or Blood's standard `f64` power function; check Blood stdlib for exact name — if `powf`/`pow` is unavailable, implement via `exp(y * ln(x))` with exact handling for integer exponents, `x == 0`, negative base + integer exponent, and negative base + fractional exponent -> `#NUM!`).
- Edge cases:
  - `0^0 == 1` (or `#NUM!` — document clearly; `1.0` matches IEEE/spreadsheet `POWER(0,0)` or check `#NUM!`, pick `1.0` for `^` and `POWER` consistently and document it).
  - `0^-1` -> `#DIV/0!` (division by zero).
  - `(-2)^0.5` -> `#NUM!` (non-real / NaN).
  - Overflow / non-finite result -> `#NUM!`.

### 4. New Built-In Functions (`src/eval/functions.blood`)
Register all 8 functions in `FunctionId` and `function_specs()` (remember: `hemo capabilities` automatically picks them up from `function_specs()`!):
1. **`POWER(base, exponent)`** (`min_args: 2, max_args: Some(2)`): shares the exact same power helper as `BinaryOp.Pow`.
2. **`ROUNDUP(number, num_digits)`** (`min_args: 2, max_args: Some(2)`): rounds **away from zero** at `10^trunc(num_digits)` precision (supports positive, zero, and negative `num_digits`, e.g. `ROUNDUP(3.2, 0) = 4`, `ROUNDUP(-3.2, 0) = -4`, `ROUNDUP(31415.9, -2) = 31500`). Non-finite -> `#NUM!`.
3. **`ROUNDDOWN(number, num_digits)`** (`min_args: 2, max_args: Some(2)`): rounds **toward zero** at `10^trunc(num_digits)` precision (`ROUNDDOWN(3.9, 0) = 3`, `ROUNDDOWN(-3.9, 0) = -3`, `ROUNDDOWN(31415.9, -2) = 31400`).
4. **`SUMIFS(sum_range, criteria_range1, criteria1, [criteria_range2, criteria2, ...])`** (`min_args: 3, max_args: None`):
   - Total args MUST be odd (`3, 5, 7, ...`); even arg count -> `#VALUE!`.
   - `sum_range` and every `criteria_range_i` MUST be a range (`Range` or `SheetRange`) and MUST have the **exact same dimensions** `(height, width)`; dimension mismatch or non-range -> `#VALUE!`.
   - Reuse existing criteria parser/matcher (`SUMIF`/`COUNTIF` rules, including `= <> >= <= > <` and `*`/`?` wildcards, case-insensitive text).
   - Use sparse iteration over populated cells of `sum_range` when safe (matching `SUMIF`'s exact error-propagation semantics). Non-finite sum -> `#NUM!`.
5. **`COUNTIFS(criteria_range1, criteria1, [criteria_range2, criteria2, ...])`** (`min_args: 2, max_args: None`):
   - Total args MUST be even (`2, 4, 6, ...`); odd arg count -> `#VALUE!`.
   - All `criteria_range_i` must be ranges of identical `(height, width)` -> else `#VALUE!`.
   - Returns count of positions matching **all** criteria simultaneously (handle blank-matching criteria cleanly!).
6. **`AVERAGEIF(range, criteria, [average_range])`** (`min_args: 2, max_args: Some(3)`):
   - Computes arithmetic mean of numeric cells matching `criteria` (ignoring non-numeric/empty cells in average range, propagating errors); if matching numeric count == 0 -> `#DIV/0!`.
7. **`AVERAGEIFS(average_range, criteria_range1, criteria1, ...)`** (`min_args: 3, max_args: None`):
   - Same argument/dimension rules as `SUMIFS`; returns mean of numeric cells in `average_range` where all criteria match; if matching numeric count == 0 -> `#DIV/0!`.
8. **`SUMPRODUCT(array1, [array2, ...])`** (`min_args: 1, max_args: None`):
   - All range arguments must have identical `(height, width)` -> else `#VALUE!`. (Scalar args are treated as 1x1.)
   - Multiplies corresponding cells across arrays and sums the products.
   - Non-numeric cells (Empty, Text, Bool) in ranges are treated as `0` (standard spreadsheet `SUMPRODUCT` behavior); errors in any cell propagate!
   - Use sparse intersection/populated-cell iteration so `SUMPRODUCT(A1:A100000, B1:B100000)` with 10 populated rows doesn't iterate 100,000 empty rows!

### 5. Tests & Evaluation
- `tests/formula_test.blood`: lex/parse `^` precedence (`-2^2`, `0-2^2`, `2^3^2`, `2^-3`, `(1+B1)^5`, `2*3^2`) and `translate_formula` with `^`.
- `tests/eval_test.blood`: `BinaryOp.Pow` evaluation and error cases (`0^-1` `#DIV/0!`, `(-2)^0.5` `#NUM!`, overflow `#NUM!`).
- `tests/conformance/functions_test.blood`: thorough tests for all 8 functions including cross-sheet ranges, dimension mismatches (`#VALUE!`), empty match (`AVERAGEIF`/`AVERAGEIFS` -> `#DIV/0!`), `ROUNDUP`/`ROUNDDOWN` positive/negative numbers & digits, `SUMPRODUCT` sparse ranges & non-numeric text-as-zero, and error propagation.
- Verify `hemo.exe capabilities` reports **34 functions** (26 + 8).

### 6. Hygiene
- Pure model/formula/eval, zero host effects, no `"Excel"` naming, no mouse/pointer references.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped)
- `powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1 -Release` -> exit 0
- Smoke-test `hemo.exe capabilities` confirming 34 functions.
- Append handoff entry to `HANDOFF_LOG.md`.
