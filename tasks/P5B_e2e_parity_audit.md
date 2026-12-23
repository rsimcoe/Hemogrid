# Task P5B: End-to-End Parity Audit (UI State Machine vs. `hemo` CLI)

## Objective
Build `tests/e2e/` to verify full agent/human parity between the windowless UI state machine (`src/ui/state/`), command layer (`src/commands/`), and headless `hemo` CLI (`src/cli/`), and audit conformance against `docs/PRODUCT_GUIDE.md` and `docs/CONTRACTS.md`.

## Allowed Files
- `tests/e2e/**`
- `HANDOFF_LOG.md`

## Requirements
1. **UI vs. CLI Parity Scenarios:**
   - Run identical workflows through both (a) scripted key sequences in `src/ui/state/` and (b) `hemo` CLI invocations using `MockFs`:
     - Creating a budget workbook with text, numbers, formulas, formatting, and column widths.
     - Copy/paste with relative and absolute (`$`) references.
     - Clearing a range (`d` vs. `:clear`), undo/redo, and saving canonically.
     - Importing CSV, mutating with formulas, exporting CSV.
     - Inspecting and explaining values and error propagation (including `#DIV/0!` and `#CIRC!`).
   - Assert identical canonical `.hemo` output and identical computed values/display strings between UI and CLI.
2. **File Coordination & Conflict Scenarios:**
   - Verify that an external file modification on disk causes both UI `:w` and CLI `hemo mutate` to fail loudly with a revision conflict, while `:w!` / `--force` and `:e!` behave as specified.
3. **Command Surface & Contract Audit:**
   - Assert every command in `src/commands/` has non-empty help text, argument completion, and test coverage.
   - Assert zero `"Excel"` identifiers in public commands/CLI/output, zero mouse/pointer handlers in `src/ui/`, and zero host-effect imports inside pure engine/state modules.
4. **Audit Report in `HANDOFF_LOG.md`:**
   - Record any contract drift, missing help text, or cross-module violations found during the audit so they can be resolved cleanly before release.

## Acceptance Criteria
- All end-to-end parity tests pass with 0 failures or skipped tests.
- Full project build and entire test suite (`model`, `formula`, `deps`, `eval`, `codec`, `engine`, `effects`, `commands`, `cli`, `ui/state`, `property`, `stress`, `e2e`) are verified green.
- Append audit summary and handoff entry to `HANDOFF_LOG.md`.
