# Task P5A: Property-Based, Fuzz & Stress Verification Suite

## Objective
Build the automated property, fuzz, and stress test suite in `tests/property/` and `tests/stress/` to verify the core correctness invariants in `docs/PRODUCT_GUIDE.md` Section 8.4.

## Allowed Files
- `tests/property/**`
- `tests/stress/**`
- `HANDOFF_LOG.md`

## Requirements
1. **Incremental vs. Full Recalculation Parity (Seeded Property Test):**
   - Generate deterministic seeded random sequences of edits (numbers, text, formulas, range formulas, edits replacing formulas, clears, copy/paste, undo, redo) and assert that after every step, incremental recalculation produces bit-for-bit identical values and errors as a fresh full recalculation.
2. **Undo / Redo Exact State Restoration:**
   - Verify that after any random sequence of transactions (cell edits, multi-cell pastes, formatting, width/height changes), undoing all steps restores the exact initial workbook state, and redoing all steps restores the exact final state.
3. **Canonical `.hemo 1` Round-Trip & Fuzzing:**
   - Property test: random valid workbooks satisfy `parse_hemo(write_hemo(wb)) == wb` and produce identical evaluated values after reload.
   - Fuzz/negative test: malformed `.hemo` inputs (broken quotes, invalid escapes, unknown versions, truncated lines, garbage tokens) and malformed formulas (deeply nested parentheses > `MAX_AST_DEPTH`, unbalanced quotes, invalid refs) MUST return structured `Diagnostic`s and never panic or crash.
4. **Scale & Stack-Safety Stress Tests:**
   - Deep dependency chain (e.g., 2,000+ chained formulas) recalculates cleanly without stack overflow.
   - Large range subscription (e.g., `=SUM(A1:A100000)`) remains sparse and fast without O(N) edge creation.
   - Sparse-grid viewport snapshot at extreme coordinates (e.g., `XFD100000`) executes in O(visible cells) time and memory.

## Acceptance Criteria
- All property, fuzz, and stress tests are deterministic (fixed seeds printed on failure) and pass with 0 failures or skipped tests.
- No production code modified unless a real bug is discovered (if a bug is found outside allowed files, document it clearly in `HANDOFF_LOG.md` with a minimal reproducer instead of editing outside your lane).
- Append handoff entry to `HANDOFF_LOG.md`.
