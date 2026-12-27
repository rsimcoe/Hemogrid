# Task P15B: Financial Math & Modern Lookup Functions (`INDEX`, `MATCH`, `XLOOKUP`, `NPV`, `IRR`, `PMT`, `PV`, `FV`)

## Objective
Implement the core financial modeling and lookup functions required for 3-statement models, DCFs, debt schedules, and dynamic analyst tables in `src/eval/functions.blood`:
- **Lookups:** `INDEX`, `MATCH`, `XLOOKUP`
- **Financial Math:** `NPV`, `IRR`, `PMT`, `PV`, `FV`

## Prerequisites
- Task `P15A` completed and verified (`blood.exe check`, `lint`, `test` all pass).

## Allowed Files
- `src/eval/functions.blood`
- `src/eval/coerce.blood` (only if small shared lookup/math helpers belong there)
- `tests/conformance/functions_test.blood`
- `tests/eval_test.blood`
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/codec/`, `src/engine/`, `src/commands/`, `src/cli/`, `src/effects/`, or `src/ui/`.

## Requirements

### 1. Modern Lookup Functions (`src/eval/functions.blood`)
1. **`INDEX(array, row_num, [col_num])`** (`min_args: 2, max_args: Some(3)`):
   - `array` must be a `Range` or `SheetRange` (scalar -> `#VALUE!`).
   - `row_num` (and optional `col_num`, default `1` for 1-column ranges; if `array` is a 1-row range and `col_num` is omitted, `row_num` indexes across the row's columns, matching standard spreadsheet `INDEX(A1:E1, 3)`!).
   - Truncate `row_num` / `col_num` to integers. `< 1` -> `#VALUE!`; out of bounds (`> height` or `> width`) -> `#REF!`.
   - Returns the exact `Value` at `(start_row + r - 1, start_col + c - 1)` (preserving `Empty`, `Number`, `Text`, `Bool`, `Error`).
2. **`MATCH(lookup_value, lookup_array, [match_type])`** (`min_args: 2, max_args: Some(3)`):
   - `lookup_array` must be a 1D range (`height == 1` OR `width == 1`); 2D range -> `#N/A` (or `#VALUE!`, document clearly; `#N/A` is standard).
   - `match_type` defaults to `1` (ascending):
     - `0` (exact match): case-insensitive text with `*`/`?` wildcards (reusing `VLOOKUP`'s exact matcher!), returns 1-based position of first match, or `#N/A`. Uses sparse populated-cell search when `lookup_value` is non-empty!
     - `1` (largest value `<= lookup_value`, assuming ascending order): scans same-type values; if none `<= lookup_value`, returns `#N/A`.
     - `-1` (smallest value `>= lookup_value`, assuming descending order): scans same-type values; if none `>= lookup_value`, returns `#N/A`.
3. **`XLOOKUP(lookup_value, lookup_array, return_array, [if_not_found], [match_mode], [search_mode])`** (`min_args: 3, max_args: Some(6)`):
   - `lookup_array` must be 1D (`height == 1` or `width == 1`), and `return_array` must be 1D with the **same length** (non-1D or mismatched length -> `#VALUE!`).
   - `match_mode` (default `0`):
     - `0`: exact match (case-insensitive text, no wildcards unless `match_mode == 2`).
     - `-1`: exact match, or next smaller item (works on unsorted arrays!).
     - `1`: exact match, or next larger item (works on unsorted arrays!).
     - `2`: wildcard match (`*`, `?`, `~` escape).
     - Any other value -> `#VALUE!`.
   - `search_mode` (default `1`):
     - `1`: search first-to-last.
     - `-1`: search last-to-first.
     - Any other value -> `#VALUE!`.
   - If not found: return `if_not_found` if provided (and non-omitted), else `#N/A`.
   - Remember: `if_not_found` is evaluated strictly via normal args unless you want lazy eval—normal eager evaluation is fine, just document it (and if `if_not_found` is not provided, return `#N/A`).

### 2. Core Financial Math Functions (`src/eval/functions.blood`)
All financial functions propagate cell/argument errors cleanly and return `#NUM!` on non-finite results or non-convergence:

4. **`NPV(rate, value1, [value2, ...])`** (`min_args: 2, max_args: None`):
   - Standard spreadsheet `NPV`: `rate` is the discount rate per period; `value1, value2, ...` (scalars and/or ranges in row-major order) are cash flows at periods $t = 1, 2, \dots, n$:
     $$\text{NPV} = \sum_{t=1}^{n} \frac{CF_t}{(1 + r)^t}$$
   - If `rate <= -1.0` (e.g., `1 + rate == 0.0`) -> `#DIV/0!` (or `#NUM!`).
   - In ranges, ignore Empty, Text, and Bool cells (do not advance $t$ for skipped non-numeric cells in ranges—standard spreadsheet `NPV` behavior!); propagate errors in ranges/scalars.
   - Note: Cash flow at $t = 0$ is added outside `NPV`, e.g. `=B1 + NPV(r, B2:B6)`.
5. **`IRR(values, [guess])`** (`min_args: 1, max_args: Some(2)`):
   - Collects numeric cash flows from `values` range in row-major order (ignoring Empty/Text/Bool, propagating errors).
   - Must contain at least one positive and at least one negative cash flow -> else `#NUM!`.
   - Default `guess = 0.1`.
   - Solve $\sum_{t=0}^{n-1} \frac{CF_t}{(1 + r)^t} = 0$ using bounded Newton-Raphson (up to e.g. 100 iterations, tolerance `1e-10`, clamping/guarding `r > -1.0`), with a bisection fallback on `[-0.9999, 10.0]` if Newton diverges or oscillates!
   - If no root converges within tolerance -> `#NUM!`.
6. **`PMT(rate, nper, pv, [fv], [type])`** (`min_args: 3, max_args: Some(5)`):
   - Defaults: `fv = 0.0`, `type = 0` (0 = end of period, nonzero = beginning of period).
   - If `nper == 0.0` -> `#NUM!` (or `#DIV/0!`).
   - If `rate == 0.0`: `-(pv + fv) / nper`.
   - Otherwise, with $f = (1 + r)^{\text{nper}}$ and $t = \text{if type} \ne 0 \{ 1.0 \} \text{ else } \{ 0.0 \}$:
     $$\text{PMT} = -\frac{r \cdot (\text{pv} \cdot f + \text{fv})}{(1 + r \cdot t) \cdot (f - 1)}$$
7. **`PV(rate, nper, pmt, [fv], [type])`** (`min_args: 3, max_args: Some(5)`):
   - Defaults: `fv = 0.0`, `type = 0`.
   - If `rate == 0.0`: `-(fv + pmt * nper)`.
   - Otherwise, with $f = (1 + r)^{\text{nper}}$:
     $$\text{PV} = -\frac{\text{pmt} \cdot (1 + r \cdot t) \cdot \frac{f - 1}{r} + \text{fv}}{f}$$
8. **`FV(rate, nper, pmt, [fv/pv], [type])`** (`min_args: 3, max_args: Some(5)` — arg 4 is `pv`, default `0.0`, arg 5 is `type`, default `0`):
   - If `rate == 0.0`: `-(pv + pmt * nper)`.
   - Otherwise:
     $$\text{FV} = -\left(\text{pv} \cdot f + \text{pmt} \cdot (1 + r \cdot t) \cdot \frac{f - 1}{r}\right)$$

### 3. Tests & Numerical Accuracy Evaluation (`tests/conformance/functions_test.blood`)
Add comprehensive conformance tests verifying:
- **`INDEX` + `MATCH`** classic 2D financial table lookup (`=INDEX(B2:E10, MATCH("EBITDA", A2:A10, 0), MATCH("2027", B1:E1, 0))`), plus 1-row `INDEX`, out-of-bounds `#REF!`, `MATCH` modes `0, 1, -1`.
- **`XLOOKUP`**: exact match, `if_not_found` fallback, `match_mode = -1` / `1` / `2` (wildcards), `search_mode = -1` (last match), cross-sheet `XLOOKUP`, dimension mismatch `#VALUE!`.
- **Financial math precision (to `1e-6` or tighter against analytical closed-form values):**
  - `NPV(0.10, -10000, 3000, 4200, 6800)` and `=B1 + NPV(0.10, B2:B4)`
  - `IRR` on standard cash-flow stream (`[-1000, 300, 400, 500]` -> verify `NPV(IRR, ...)` residual `< 1e-8`), negative IRR, all-positive `#NUM!`, custom `guess`.
  - `PMT(0.05/12, 360, 300000)` (30-year mortgage = `-1610.4648...`), `rate = 0`, `type = 1` (annuity due).
  - `PV` and `FV` round-trip consistency: `PV(r, n, PMT(r, n, -100000, 0, 0), 0, 0) ≈ 100000` and `FV(r, n, PMT(r, n, -100000, 50000, 0), -100000, 0) ≈ 50000`.
- Verify `hemo.exe capabilities` reports **42 functions** (34 + 8).

### 4. Hygiene
- Pure `src/eval/`, zero host effects, no `"Excel"` naming, no mouse/pointer references.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped)
- `powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1 -Release` -> exit 0
- Smoke-test `hemo.exe capabilities` confirming 42 functions.
- Append handoff entry to `HANDOFF_LOG.md`.
