# Task P13B: Zero-Copy Formula Evaluation & Pre-Indexed Sheet Lookup

## Objective
Eliminate the massive per-formula allocation and $O(F \times N)$ full-sheet scanning overhead in `src/engine/engine.blood`:
1. `eval_formula()` currently calls `formula.extract_all_refs(ast)` again, iterates **every** key in `sheet.inputs` and `e.values` for each range reference, copies values into a brand-new `Map<CellKey, Value>`, and clones `e.workbook.sheet_names()` on **every single formula evaluation**.
2. `cycle_diagnostics()` calls `e.asts.get_cloned(key)`, deep-cloning the entire recursive `model.Expr` AST tree on every recalculation.
3. `EngineLookup.get_sheet_value()` linearly scans `Vec<str>` with case-insensitive comparison on every cross-sheet cell read.

After `P13B`, evaluating a formula does **zero** full-sheet key scans, **zero** per-formula `Map` cloning, **zero** `sheet_names` cloning, and **zero** AST deep-cloning.

## Prerequisites
- Task `P13A` completed (`benchmarks/results/p13a_baseline.json` captured).
- Existing build and tests pass (`blood.exe check`, `blood.exe lint`, `blood.exe test`).

## Allowed Files
- `src/engine/engine.blood`
- `src/eval/eval.blood` (ONLY if needed to accept read-borrowed AST / lookup without cloning; do not change public function signatures or `eval_expr` semantics)
- `tests/engine_test.blood`
- `tests/property/engine_parity_test.blood`
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/codec/`, `src/commands/`, `src/cli/`, or `src/ui/`.

## Requirements

### 1. Pre-Indexed Sheet Name Table in `Engine` (`src/engine/engine.blood`)
- Maintain a cached lowercase sheet-name lookup map on `Engine` (e.g., `priv sheet_name_index: Map<str, model.SheetId>`), rebuilt on `Engine.from_workbook`, `recalc_all`, and any sheet mutation (`AddSheet`, `RemoveSheet`, `RenameSheet`, plus `undo`/`redo` of sheet mutations).
- Add a small helper `ascii_lower(s: str) -> str` (matching `model.sheet_names_equal_ci` semantics) to resolve cross-sheet names in $O(1)$ hash lookup instead of $O(S)$ linear scan.
- Keep `Engine.find_sheet` and `Workbook.find_sheet_index` semantics 100% identical (case-insensitive ASCII match).

### 2. Zero-Copy `EngineLookup` (`src/engine/engine.blood`)
- **Do NOT** build a per-formula `needed: Set<CellKey>` or `cells: Map<CellKey, Value>`, and **do NOT** call `formula.extract_all_refs(ast)` inside `eval_formula()`.
- Instead, evaluate directly against `Engine`'s existing `e.values`, `e.workbook.sheets`, and `e.sheet_name_index`:
  - Check Blood 0.0.19's borrowing/view rules for `impl eval.ValueLookup`:
    - Remember: in Blood, non-`move`/`mut` parameters are read borrows! Also check if `EngineLookup` can hold a lightweight reference/view or if Blood requires an owned struct for `EvalContext<L>`.
    - **If Blood requires owned fields in `EngineLookup` (no borrowed struct fields):**
      - Pass a shared `EngineSnapshot` / single lookup instance constructed **once per `recalc_all` or `recalc_changed` pass** rather than once per formula cell! Even better: keep a single `eval_values` / `EngineLookup` alive across the topological evaluation loop, updating `lookup.values.insert(key, v)` in place as each formula finishes and updating `lookup.sheet = key.sheet` before each `eval_expr` call!
      - Notice why this works: in `recalc_all` / `recalc_changed`, we evaluate cells in topological order. Updating the lookup map in place (or swapping `e.values` into the lookup for the duration of the loop and moving it back into `e.values` at the end!) means **ZERO** map clones across all 25,000 formulas!
    - Also ensure literal (non-formula) cell inputs are either read directly from `sheets[si].inputs` on miss or seeded into `e.values` on load/edit (`SetCellInput` for non-formula inputs inserts `input_value(input)` into `e.values`, and `.Empty` removes it) so `lookup.get_value` is a **single `Map.lookup(key)`** with no fallback sheet scan!
    - **Verify carefully:** If non-formula values are stored in `e.values`, check `tests/property/engine_parity_test.blood` and `tests/stress/scale_stress_test.blood` (`check_value_maps_equal(e.values, full.values)`): both `e` and `full` will populate `e.values` identically, AND `cell_value(e, addr)` remains exact! Verify whether any existing test checks `e.values.len()` directly (search `tests/` for `.values` first).

### 3. Eliminate AST Deep-Cloning During Evaluation (`src/engine/engine.blood`)
- In `cycle_diagnostics()` (around line 625): replace `match e.asts.get_cloned(key)` with `match e.asts.get_view(key)` (or `eval_expr` taking a read-borrowed `model.Expr`, which Blood already does for non-`move` params!).
- Verify zero unnecessary `.clone()` calls in the `cycle_diagnostics` evaluation loop.

### 4. Hygiene
- Keep `src/engine/` 100% pure (no file I/O, clock, or stdio).
- Strictly NO `"Excel"` naming and NO mouse/pointer references.
- Preserve exact error semantics (`#REF!`, `#CIRC!`, `#VALUE!`, `#NAME?`, `#DIV/0!`, `#NUM!`, `#N/A`), cross-sheet behavior, and undo/redo behavior.

## Evaluation & Verification Criteria
1. **Correctness:**
   - `blood.exe check` -> `ok: check`
   - `blood.exe lint` -> `ok: 0 lint findings`
   - `blood.exe test` -> all existing tests (272+) pass, 0 failed, 0 skipped.
   - Add a unit test in `tests/engine_test.blood` verifying cross-sheet case-insensitive lookup after `add_sheet`, `rename_sheet`, `delete_sheet`, and `undo`/`redo` (confirming `sheet_name_index` never goes stale).
2. **Performance Evaluation (Required):**
   - Build release binary: `powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1 -Release`
   - Run `powershell -ExecutionPolicy Bypass -File benchmarks/run_perf.ps1 -Label p13b_zero_copy -OutJson benchmarks/results/p13b_zero_copy.json -Iterations 3`
   - Compare `p13b_zero_copy.json` vs `p13a_baseline.json` for W1–W4 (wall time, CPU time, peak RAM) and include the before/after delta table in `HANDOFF_LOG.md`.
