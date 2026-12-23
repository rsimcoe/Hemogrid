# Hemogrid Agent Instructions

Read `docs/PRODUCT_GUIDE.md` and `docs/CONTRACTS.md` before writing code.

## Non-Negotiable Rules
1. **Stay in your lane:** Only edit files inside your assigned module directory, its tests, and `HANDOFF_LOG.md`. Never modify `src/model/` unless your task explicitly says so.
2. **Simple code wins:** Prefer plain data structures, flat control flow, and table-driven registries over deep abstractions or closures.
3. **One semantic core:** Never duplicate formula parsing, reference translation, calculation, or formatting logic outside `src/engine/` and its sub-modules.
4. **Pure engine, explicit effects:** No file I/O, clock, or stdio calls inside `src/model/`, `src/formula/`, `src/deps/`, `src/eval/`, `src/codec/`, `src/engine/`, or `src/ui/state/`. All host interaction goes through `src/effects/`.
5. **No mouse, no "Excel" naming:** Never add pointer/mouse handlers or use "Excel" in code, commands, or package names.
6. **Verify before finishing:** Run the project build and your module's full test suite. Do not mark a task complete with failing or skipped tests.

## Required Handoff Entry
Before ending your session, append a short block to `HANDOFF_LOG.md`:
- **Task ID & Module**
- **Files Created / Modified**
- **Tests Run & Pass/Fail Count**
- **Assumptions or Contract Questions** (flag anything ambiguous for review)