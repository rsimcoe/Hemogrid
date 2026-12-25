# Task P13D: Sparse Columnar Value Index & Vectorizable Range Fast Paths

## Objective
Eliminate the final major calculation bottleneck in `src/eval/functions.blood` and `src/engine/engine.blood`:
- Currently, every range function (`SUM`, `AVERAGE`, `MIN`, `MAX`, `COUNT`, `COUNTA`, `SUMIF`, `COUNTIF`, `AND`, `OR`, `CONCAT`, `VLOOKUP`) iterates **every `(row, col)` coordinate** in the range rectangle and performs a hash-map lookup per coordinate.
- On `=SUM(A1:A100000)` with 3 populated cells, it executes 100,000 hash-map probes. On 25,000 populated rows x 200 rollup formulas, it executes 5,000,000 hash-map probes with enum/struct overhead on every cell.

Introduce a **per-sheet sparse column index** inside `src/engine/` and a clean range-iteration hook on `eval.ValueLookup` (keeping `src/eval/` 100% decoupled from `src/engine/`), so:
1. Sparse ranges visit **only populated cells** (3 iterations instead of 100,000).
2. Dense numeric ranges iterate tight, cache-friendly sorted column slices (auto-vectorizable under `--release --opt 3 --lto thin`).
3. `VLOOKUP` and `SUMIF`/`COUNTIF` avoid scanning empty rows.

## Prerequisites
- Tasks `P13A`, `P13B`, and `P13C` completed and verified.
- Existing build and tests pass (`blood.exe check`, `blood.exe lint`, `blood.exe test`).

## Allowed Files
- `src/eval/eval.blood`
- `src/eval/functions.blood`
- `src/engine/engine.blood`
- `tests/eval_test.blood`
- `tests/conformance/functions_test.blood`
- `tests/engine_test.blood`
- `tests/stress/scale_stress_test.blood`
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/codec/`, `src/commands/`, `src/cli/`, or `src/ui/`.

## Requirements

### 1. Sparse Range Hook on `eval.ValueLookup` (`src/eval/eval.blood`)
Extend `eval.ValueLookup` with a clean, pure, read-only method for retrieving populated cells in a range in deterministic `(row, col)` (or column-major `(col, row)`) order without allocating empty cells:
- Example signature (adjust to Blood's exact trait/ownership ergonomics):
  ```blood
  pub struct RangeCell {
      pub addr: model.CellAddr
      pub value: model.Value
  }

  pub trait ValueLookup {
      fn get_value(lookup: Self, addr: model.CellAddr) -> model.Value
      fn get_sheet_value(lookup: Self, sheet: str, addr: model.CellAddr) -> model.Value
      /// Returns .Ok(populated_cells) for the range (sorted by row, then col; Empty cells omitted),
      /// or .Err(ErrorCode.Ref) if `sheet` is .Some(name) and does not exist.
      fn range_populated(lookup: Self, sheet: Option<str>, range: model.Range) -> Result<Vec<RangeCell>, model.ErrorCode>
  }
  ```
- Even better for pure numeric aggregations (`SUM`, `AVERAGE`, `MIN`, `MAX`, `COUNT`): also consider a fast summary hook on `ValueLookup` (or let `range_populated` / per-column numeric slice handle it):
  ```blood
  pub struct NumericRangeStats {
      pub count: u64
      pub sum: f64
      pub min: f64
      pub max: f64
      pub has_error: Option<model.ErrorCode>
  }
  ```
  - **CRITICAL SEMANTIC CHECK:** Match `src/eval/functions.blood`'s exact left-to-right / row-major error propagation order! If a range contains an error cell (`Value.Error(e)`), the **first** error in row-major `(row, col)` order MUST be returned. Verify this carefully against `tests/conformance/functions_test.blood`!
  - Implement `range_populated` (and any optional numeric-stats helper) on `MapLookup`, `MultiSheetMapLookup`, and `Engine`'s lookup implementation.

### 2. Per-Sheet Sparse Column Index in `Engine` (`src/engine/engine.blood`)
- Maintain a per-sheet index of populated cells organized by column (e.g., `col_rows: Map<(model.SheetId, model.Col), Vec<u32>>` kept sorted, or a sorted `Vec<u32>` per populated column with binary search for `start_row..=end_row`):
  - **Important:** When updating a cell value in `Engine` (insert/update/remove), keep the column's sorted row list in sync (during `recalc_all`, build the column lists once and sort each column once in $O(K \log K)$; during incremental edits, binary-search insert/remove only when a cell transitions between empty and non-empty!).
  - For a range query `(sheet, r)`:
    - Iterate only `c` from `r.start.col` to `r.end.col` (or only populated columns in `[r.start.col, r.end.col]`).
    - Binary-search `start_row` in `col_rows[(sheet, c)]` and walk linearly until `row > r.end.row`.
    - For single-column ranges (the 95% case in financial models: `SUM(B2:B25001)`, `SUMIF(A2:A25001, ...)`, `VLOOKUP(key, A2:D25001, 3, FALSE)`), walking one column's sorted rows is already in row-major order with **zero sorting** and **zero empty-row visits**!
    - For multi-column ranges, collect or merge in row-major `(row, col)` order so error propagation order is 100% identical to the dense loop.

### 3. Update Range Functions to Use Sparse Traversal (`src/eval/functions.blood`)
- Update `SUM`, `AVERAGE`, `MIN`, `MAX`, `COUNT`, `COUNTA`, `AND`, `OR`, `CONCAT`, `SUMIF`, `COUNTIF`, and `VLOOKUP` to use the sparse range hook instead of iterating every empty `(row, col)` coordinate:
  - **`SUMIF` / `COUNTIF`:**
    - Watch out for criteria that match blank cells (e.g., `""` or `"="` or `"<>foo"`). If the criterion can match `Value.Empty`, compute the count of empty cells in the criteria range directly as `total_cells_in_range - populated_count` (and for `SUMIF`, only populated cells in `sum_range` can contribute non-zero sums anyway!). Verify all edge cases against `tests/conformance/functions_test.blood`!
  - **`VLOOKUP`:**
    - Search only populated cells in the first column of `table_array` (unless the lookup key itself is empty/matches empty, in which case preserve exact blank-match behavior).
  - **`AND` / `OR` / `CONCAT`:**
    - Empty cells are already ignored by `AND`, `OR`, and `CONCAT`, so iterating only populated cells is 100% semantically identical and dramatically faster.
- **Zero semantic drift:** Every single existing conformance test in `tests/conformance/functions_test.blood` and property test in `tests/property/engine_parity_test.blood` must pass unchanged!

### 4. Tests
- Add tests in `tests/eval_test.blood` and `tests/conformance/functions_test.blood` covering:
  - Sparse huge ranges (`=SUM(A1:A100000)`, `=SUMIF(A1:A100000, "x", B1:B100000)`, `=COUNTIF(A1:A100000, "")`, `=VLOOKUP("k", A1:B100000, 2, FALSE)`).
  - Multi-column error propagation order (row-major first error wins).
- Add a stress test in `tests/stress/scale_stress_test.blood` verifying 100 sparse formulas over `A1:A500000` recalculate rapidly and match full recalculation.

### 5. Hygiene
- `src/eval/` MUST NOT import `src/engine/` or `src/deps/`.
- Pure engine, no host effects, no `"Excel"` naming, no mouse/pointer references.

## Evaluation & Verification Criteria
1. **Correctness:**
   - `blood.exe check` -> `ok: check`
   - `blood.exe lint` -> `ok: 0 lint findings`
   - `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped).
2. **Full Phase 13 Performance Evaluation (Required):**
   - Build release binary: `powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1 -Release`
   - Run `powershell -ExecutionPolicy Bypass -File benchmarks/run_perf.ps1 -Label p13d_final -OutJson benchmarks/results/p13d_final.json -Iterations 5`
   - Produce a **Phase 13 Before/After Performance Summary Table** in `HANDOFF_LOG.md` comparing `p13a_baseline` -> `p13b_zero_copy` -> `p13c_indexed_deps` -> `p13d_final` across W1–W4 (Wall ms, CPU ms, Peak RAM MB, and speedup multiplier `x`).
