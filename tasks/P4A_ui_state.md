# Task P4A: Windowless Modal UI State Machine & 2D Viewport

## Objective
Implement `src/ui/state/` as a 100% pure, windowless UI state machine and 2D virtualized viewport model matching `docs/PRODUCT_GUIDE.md` Sections 3.1, 4, and 7.

## Allowed Files
- `src/ui/state/**`
- `tests/ui_state_test.*`
- `tests/golden/**`
- `HANDOFF_LOG.md`

## Requirements
1. **Strict Purity & Keyboard-Only Invariant:**
   - Zero host effects, zero windowing imports, zero mouse/pointer event types or handlers.
   - Drive all state transitions through plain keyboard input events (`handle_key(key_event) -> UiAction`).
2. **Five Modes (`docs/PRODUCT_GUIDE.md` Section 4):**
   - **Normal** (initial mode): `h/j/k/l` & arrow navigation, `gg`/`G`, `v` (Visual), `i`/`Enter` (Insert), `y` (copy), `d` (clear contents—NOT delete rows), `p` (paste top-left at active cell), `u` (undo), `Ctrl+r` (redo), `:` (Command), `/` (Search), `?` (searchable key reference overlay).
   - **Insert:** Ordinary typing routes to the editor buffer (single-letter Normal shortcuts MUST NOT intercept text entry). `Esc` **commits** the edit and returns to Normal. Provide an explicit cancel key (e.g., `Ctrl+c`) that discards the edit. `Enter` / `Shift+Enter` commit and move down/up; `Tab` / `Shift+Tab` commit and move right/left.
   - **Visual:** Selection anchor + active cursor defining a normalized rectangular range; motions extend selection; `y`, `d`, `:` operate on the selected range.
   - **Command:** `:` command line buffer with tab completion via `src/commands/complete()` and execution via `src/commands/execute()`.
   - **Search:** `/text` search across values and formulas, with `n` / `N` next/previous match navigation.
3. **2D Virtualized Viewport Data:**
   - Track `viewport_origin: CellAddr`, `viewport_cols: u16`, `viewport_rows: u16`, automatically scrolling horizontally and vertically to keep `active_cell` visible.
   - Expose `render_snapshot() -> ViewportSnapshot` as plain data containing ONLY the visible window (`O(visible_rows * visible_cols)` work, independent of populated sheet size): viewport origin/size, visible cells (address, input, display string, style, error), active cell, selection range, current mode, editor buffer, status line, and any pending external-change prompt state.
4. **Golden Text Views & Scripted Key-Sequence Tests:**
   - Provide a deterministic text renderer for `ViewportSnapshot` to support golden snapshot tests without a window.

## Acceptance Criteria
- Scripted key-sequence tests verify all 5 modes, `Esc`-commits-edit in Insert, `d`-clears-contents, top-left paste with formula translation, `u`/`Ctrl+r` undo/redo, `/` + `n`/`N` search, `:` command completion/execution, `?` help overlay, and viewport scrolling on sparse coordinates (e.g., jumping to `Z50000`).
- Golden snapshot tests in `tests/golden/` pass deterministically.
- Zero dependencies on `src/ui/native/` or host effects.
- Build and test suite pass with 0 warnings/failures.
- Append handoff entry to `HANDOFF_LOG.md`.
