# Task P13C: Spatially Indexed Range Subscriptions & Bulk-Load DepGraph

## Objective
Eliminate the quadratic $O(R^2)$ and $O(V \times R)$ range-subscription bottlenecks in `src/deps/deps.blood`:
1. `DepGraph.range_subs` is currently a flat `Vec<RangeSub>`. Every `set_sheet_dependencies()` linearly filters the entire `Vec<RangeSub>` ($O(R)$ per edit, $O(R^2)$ on `recalc_all`!).
2. `DepGraph.dependents(cell)` and every BFS node expansion in `DepGraph.recalc_plan()` scan the entire `range_subs` vector ($O(V \times R)$).

Replace this with an indexed, spatially bucketed range-subscription store and a bulk-load fast path, while keeping the graph 100% pure, iterative (stack-safe), and deterministic.

## Prerequisites
- Task `P13B` completed and verified.
- Existing build and tests pass (`blood.exe check`, `blood.exe lint`, `blood.exe test`).

## Allowed Files
- `src/deps/deps.blood`
- `src/engine/engine.blood` (ONLY to call bulk-load / new `DepGraph` helpers during `recalc_all` if added)
- `tests/deps_test.blood`
- `tests/stress/scale_stress_test.blood`
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/eval/`, `src/codec/`, `src/commands/`, `src/cli/`, or `src/ui/`.

## Requirements

### 1. Slot-Table & Owner-Indexed Range Subscriptions (`src/deps/deps.blood`)
- Store subscriptions in an arena/slot table (`subs: Vec<Option<RangeSub>>` + `free_slots: Vec<u64>`, or a compact slot map with `active_sub_count: u64`) so each subscription has a stable `SubId = u64`.
- Maintain `owner_subs: Map<model.CellKey, Vec<u64>>`:
  - When `set_sheet_dependencies(cell, ...)` removes old subscriptions for `cell`, it looks up ONLY `owner_subs[cell]` ($O(\text{subs owned by cell})$, typically 0–2) instead of scanning all subscriptions in the workbook!
  - `range_subscription_count()` returns `active_sub_count` in $O(1)$.
  - `precedents(cell)` and `precedent_keys(cell)` look up ONLY `owner_subs[cell]` instead of scanning all subscriptions!

### 2. Spatial Bucket Index for Fast `dependents` & `recalc_plan` (`src/deps/deps.blood`)
- Partition each sheet into coarse spatial buckets so point queries (`cell` -> matching range subscriptions) only inspect overlapping buckets:
  - Use a deterministic bucket key, e.g. `BucketKey { sheet: model.SheetId, col_bucket: u32, row_bucket: u32 }` with `COL_BUCKET_SIZE = 16`, `ROW_BUCKET_SIZE = 256` (or similar well-tuned constants).
  - **Large-range overflow bucket:** If a range spans more than `MAX_BUCKETS_PER_SUB` (e.g., > 64 buckets, such as `=SUM(A1:A100000)` or `=SUM(A1:Z100000)`), do **NOT** insert it into hundreds of buckets! Instead, place it in a per-sheet `large_subs: Map<model.SheetId, Vec<u64>>` list (so sparse giant ranges remain $O(1)$ to insert and never blow up memory!).
  - On `dependents(cell)` and during `recalc_plan()` BFS:
    1. Look up `buckets[bucket_of(cell)]` and check `sub.range.contains(cell.addr)`.
    2. Look up `large_subs[cell.sheet]` and check `sub.range.contains(cell.addr)`.
    3. Deduplicate subscribers via the existing `Set<model.CellKey>` / visited set.
  - On removal of `sub_id`, remove it from `subs[sub_id] = .None`, decrement `active_sub_count`, and clean up bucket entries (either directly or lazily tombstoned when reading buckets + compacted if tombstones exceed a threshold — direct removal or clean tombstone compaction both work; keep it simple and leak-free!).

### 3. Bulk-Load Fast Path & Levelized Recalc Order (`src/deps/deps.blood`, `src/engine/engine.blood`)
- In `recalc_all()` (`src/engine/engine.blood`), `e.graph.clear()` is called first, so no old edges exist. Add `DepGraph.add_sheet_dependencies_unchecked(mut g, cell, direct_keys, range_subs)` (or fast-path when `cell` has no prior entries in `g.precedents`/`g.owner_subs`) so initial load skips unnecessary removal work.
- Add `pub fn DepGraph.recalc_levels(g: DepGraph, changed: Vec<model.CellKey>) -> (Vec<Vec<model.CellKey>>, Set<model.CellKey>)` using Kahn's algorithm grouped by topological depth level (each level contains independent cells sorted deterministically by `cmp_cell_key`). Keep `recalc_plan()` intact (either delegating to or flattening `recalc_levels()` so all existing callers and tests stay 100% compatible).

### 4. Tests & Stress Scale Coverage
- In `tests/deps_test.blood`:
  - Test bucketed subscriptions, multi-bucket ranges, large-range overflow (`A1:A100000`), removal/re-insertion (slot reuse), cross-sheet isolation, and `recalc_levels` grouping.
- In `tests/stress/scale_stress_test.blood`:
  - Add a new stress test: **5,000 range-subscription formulas** (`B1..B5000 = SUM(A1:A20)`, etc.) verifying exact `range_subscription_count() == 5000`, fast incremental single-cell edit propagation, cycle detection, and 100% parity with fresh full recalculation.

### 5. Hygiene
- Pure data structures and iterative algorithms only (no recursion, no host effects).
- Strictly NO `"Excel"` naming and NO mouse/pointer references.

## Evaluation & Verification Criteria
1. **Correctness:**
   - `blood.exe check` -> `ok: check`
   - `blood.exe lint` -> `ok: 0 lint findings`
   - `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped).
2. **Performance Evaluation (Required):**
   - Build release binary: `powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1 -Release`
   - Run `powershell -ExecutionPolicy Bypass -File benchmarks/run_perf.ps1 -Label p13c_indexed_deps -OutJson benchmarks/results/p13c_indexed_deps.json -Iterations 3`
   - Compare `p13c_indexed_deps.json` against `p13b_zero_copy.json` and `p13a_baseline.json` (especially W2, W3, W4) and record the delta table in `HANDOFF_LOG.md`.
