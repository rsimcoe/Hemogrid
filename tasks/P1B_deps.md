# Task P1B: Dependency Graph, Range Subscriptions & Cycle Detection

## Objective
Implement `src/deps/` to track cell dependencies, range subscriptions, dirty propagation, topological evaluation order, and `#CIRC!` cycle detection.

## Allowed Files
- `src/deps/**`
- `tests/deps_test.*`
- `HANDOFF_LOG.md`

## Requirements
1. **Sparse Direct Edges:** Track direct cell-to-cell dependencies (`CellKey -> Set<CellKey>`).
2. **Range Subscriptions:** Store range dependencies as `(Range, subscriber: CellKey)` rather than materializing an edge for every cell in large ranges (e.g., `A1:A100000`).
3. **Clean Updates:** `set_dependencies(cell: CellKey, direct_refs: List<CellAddr>, range_refs: List<Range>)` MUST remove all previous direct edges and range subscriptions for `cell` before registering new ones.
4. **Incremental Dirty Subgraph & Topo Sort:**
   - Given a set of changed `CellKey`s, compute the affected downstream subgraph iteratively (NO unbounded recursion).
   - Return an ordered recalculation plan: `(eval_order: List<CellKey>, circular_cells: Set<CellKey>)`.
   - Any cell in a cycle is placed in `circular_cells` (so the engine assigns `#CIRC!`); downstream dependents of circular cells remain in `eval_order` so `#CIRC!` propagates naturally.
5. **Inspection Queries:** Provide `precedents(cell) -> (List<CellAddr>, List<Range>)` and `dependents(cell) -> List<CellKey>` for `hemo inspect` and `hemo explain`.

## Acceptance Criteria
- Tests verify direct chains, diamond dependencies, range subscription triggers (including a 100,000-row range without O(N) edge creation), old-dependency cleanup on formula replacement, self-cycles (`A1 = =A1`), multi-cell cycles (`A1 -> B1 -> A1`), and a 2,000-cell deep chain without stack overflow.
- Zero dependencies outside `src/model/`.
- Append handoff entry to `HANDOFF_LOG.md`.
