# Task P2A: Core Calculation Engine, Transactions & Undo/Redo

## Objective
Implement `src/engine/` to coordinate `src/model/`, `src/formula/`, `src/deps/`, and `src/eval/` into a pure, deterministic spreadsheet engine with atomic transactions, automatic undo/redo, incremental recalculation, display formatting, and inspection/explanation queries.

## Allowed Files
- `src/engine/**`
- `tests/engine_test.*`
- `HANDOFF_LOG.md`

## Requirements
1. **Engine State (Pure, UI-Free):**
   - Own `Workbook`, cached computed `Value`s (sparse), cached parsed ASTs, `DepGraph`, undo stack, and redo stack.
   - Maintain strict purity: NO file I/O, clock, or stdio calls inside `src/engine/`.
2. **Atomic Transactions over `PrimitiveMutation`:**
   - Funnel all state changes (`SetCellInput`, `SetCellStyle`, `SetColWidth`, `SetRowHeight`) through a `Transaction` API that records exact before/after state for every primitive mutation.
   - Reject syntactically invalid formulas before committing, returning structured `Diagnostic`s without mutating or erasing existing cell inputs.
   - Multi-cell operations (e.g., range clear, paste, range format) MUST commit as a single transaction producing one undo entry.
   - Clear the redo stack whenever a new transaction commits.
3. **Automatic Undo & Redo:**
   - `undo()` and `redo()` replay the inverse/forward `PrimitiveMutation` list and trigger incremental recalculation.
   - Restored state (inputs, styles, layout, and computed values) MUST match the exact prior document state.
4. **Incremental & Full Recalculation:**
   - On cell input changes: re-parse formulas, update `DepGraph`, compute the dirty subgraph via `src/deps/`, assign `#CIRC!` to circular cells, and evaluate `eval_order` via `src/eval/`.
   - Provide `recalc_all()` for initial load and parity verification. Incremental recalc MUST produce identical values to full recalc.
5. **Copy/Paste & Display Formatting:**
   - Provide range copy/paste using `src/formula/` reference translation (relative shifts, `$` fixed, out-of-bounds -> `#REF!`), anchoring pasted rectangles with their top-left cell at the target cell.
   - Provide canonical display formatting (`format_value(value, style) -> String`) for `General`, `Number(decimals)`, `Currency`, and `Percent` so UI and CLI share one formatting implementation.
6. **Inspection & Explanation Queries:**
   - `inspect(addr)`: return input, computed value, display string, error (if any), precedents, and dependents.
   - `explain(addr)`: return a bounded evaluation trace showing why the cell has its value, including upstream dependencies and error origin (if an error propagated).

## Acceptance Criteria
- Unit tests verify single/multi-cell transactions, undo/redo round-trips (inputs, formulas, styles, widths/heights), incremental vs. full recalculation parity, circular reference propagation, copy/paste reference translation, invalid formula rejection without data loss, display formatting, and `inspect`/`explain` outputs.
- Zero host effects; dependencies limited to `src/model/`, `src/formula/`, `src/deps/`, `src/eval/`, and `src/codec/` (if needed for TSV/workbook helpers).
- Build and test suite pass with 0 warnings/failures.
- Append handoff entry to `HANDOFF_LOG.md`.
