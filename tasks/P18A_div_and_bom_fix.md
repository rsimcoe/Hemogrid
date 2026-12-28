# Task P18A: Safe Division `DIV(numerator, denominator, [fallback])` & `--stdin`/`--script` UTF-8 BOM Strip

## Objective
1. Add the analyst-friendly **`DIV(numerator, denominator, [fallback])`** function to `src/eval/` (bringing Hemogrid from 48 → **49 functions**):
   - Automatically returns `0` (or the optional 3rd `fallback` argument) whenever `denominator == 0`, either operand evaluates to an error (`#DIV/0!`, `#VALUE!`, `#N/A`, `#REF!`, etc.), numeric coercion fails, or the quotient is non-finite—eliminating repetitive `=IFERROR(a/b, 0)` wrappers across financial models!
2. Strip an optional leading UTF-8 BOM (`\uFEFF` / bytes `0xEF 0xBB 0xBF`) from `--stdin` and `--script` input in `hemo mutate` (`src/cli/main.blood`), fixing the real Windows PowerShell 5.1 piping quirk caught during FinModel-Bench.

## Prerequisites
- Phase 17 committed and verified (`blood.exe check`, `lint`, `test` -> 370 passed, 0 failed, 0 skipped).

## Allowed Files
- `src/eval/eval.blood` (lazy/error-safe `DIV` handling if needed so operand errors return fallback cleanly)
- `src/eval/functions.blood` (register `FunctionId.Div` and implement `fn_div`)
- `src/cli/main.blood` (strip optional leading UTF-8 BOM in `--stdin` / `--script` line splitting)
- `tests/eval_test.blood`
- `tests/conformance/functions_test.blood`
- `tests/cli_test.blood`
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/codec/`, `src/engine/`, `src/commands/`, `src/effects/`, or `src/ui/`.

## Requirements

### 1. `DIV(numerator, denominator, [fallback])` (`src/eval/functions.blood`, `src/eval/eval.blood`)
- Register in `FunctionId` (`Div`) and `function_specs()`:
  ```blood
  FunctionSpec { id: .Div, name: "DIV", min_args: 2, max_args: .Some(3) }
  ```
- **Exact semantics:**
  - Arity `< 2` or `> 3` -> `#VALUE!`.
  - Evaluate `numerator` and `denominator` (and if 3rd arg `fallback` is supplied, evaluate it ONLY when needed or read its value; lazy fallback evaluation in `eval_expr_depth` just like `IFERROR` is cleanest so `DIV(10, 2, 1/0)` returns `5`!).
  - Default fallback when 3rd arg is omitted: `Value.Number(0.0)`.
  - If `numerator` is a range/non-scalar OR `Value.Error(_)` OR fails `to_number` -> return `fallback`.
  - If `denominator` is a range/non-scalar OR `Value.Error(_)` OR fails `to_number` -> return `fallback`.
  - If `den == 0.0` -> return `fallback`.
  - Compute `q = num / den`. If `!std.f64.is_finite(q)` -> return `fallback`.
  - Otherwise return `Value.Number(if q == 0.0 { 0.0 } else { q })` (normalizes `-0.0` to `0.0`).
  - Note: Also make sure direct `call_function(.Div, args, ctx)` works identically when invoked outside `eval_expr`!

### 2. Strip Leading UTF-8 BOM in `hemo mutate --stdin` / `--script` (`src/cli/main.blood`)
- In the helper that splits `--stdin` / `--script` text into command lines:
  - If the input text begins with the UTF-8 BOM bytes (`0xEF`, `0xBB`, `0xBF`, i.e., `text.len() >= 3 && text.byte(0) == 0xEF && text.byte(1) == 0xBB && text.byte(2) == 0xBF`), strip those 3 leading bytes before splitting lines!
  - Also trim any stray BOM on the first non-empty line if needed.
  - This ensures Windows PowerShell 5.1 here-strings piped into `hemo.exe mutate file.hemo --stdin` never fail with `Unknown command: \ufeff...`.

### 3. Tests
- `tests/conformance/functions_test.blood` & `tests/eval_test.blood`:
  - Update function count assertion (`48 -> 49`).
  - Test `=DIV(10, 4)` -> `2.5`
  - Test `=DIV(10, 0)` -> `0`
  - Test `=DIV(0, 0)` -> `0`
  - Test `=DIV(10, 0, -1)` -> `-1`
  - Test `=DIV(10, 0, "N/A")` -> `"N/A"`
  - Test `=DIV(1/0, 5)` -> `0` (error in numerator caught!)
  - Test `=DIV(5, 1/0)` -> `0` (error in denominator caught!)
  - Test `=DIV("bad", 2)` -> `0` (coercion error caught!)
  - Test `=DIV(10, 2, 1/0)` -> `5` (lazy fallback not evaluated on success!)
  - Test `=DIV(10)` and `=DIV(10, 2, 0, 1)` -> `#VALUE!` (wrong arity)
- `tests/cli_test.blood`:
  - Add a `MockStdio` test piping a UTF-8 BOM-prefixed command script (`"\u{FEFF}set A1 42\nset B1 =DIV(A1, 0)\n"`) into `hemo mutate --stdin`, verifying exit 0 and `B1 == 0`.
  - Verify `hemo capabilities` reports **49 functions** including `DIV` (`min_args: 2, max_args: 3`).

### 4. Hygiene
- Pure `src/eval/`, zero host effects, no `"Excel"` naming, no mouse/pointer references.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped)
- `powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1 -Release` -> exit 0
- Smoke-test PowerShell 5.1 pipe into `hemo.exe mutate <temp.hemo> --stdin` and `hemo.exe capabilities` (49 functions).
- Append handoff entry to `HANDOFF_LOG.md`.
