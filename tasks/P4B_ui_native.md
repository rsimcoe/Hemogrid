# Task P4B: Native Windows Blood UI Grid, Editor Overlay & Accessibility

## Objective
Implement `src/ui/native/` as the thin native Windows Blood UI presentation shell over `src/ui/state/`, `src/commands/`, and `src/effects/`, matching `docs/PRODUCT_GUIDE.md` Sections 3.1, 4, 5, and 7.

## Allowed Files
- `src/ui/native/**`
- `tests/ui_native_test.*`
- `HANDOFF_LOG.md`

## Requirements
1. **Thin Presentation Shell Only:**
   - Render exclusively from `ViewportSnapshot` produced by `src/ui/state/`.
   - Never calculate formulas, translate references, format numbers, or implement business logic in `src/ui/native/`.
2. **2D Virtualized Grid & Chrome:**
   - Render column headers, row headers, visible cells (respecting column widths, row heights, bold, fill, alignment), active cell highlight, Visual selection highlight, status line (mode, active address, pending input, errors, command feedback), and `?` searchable key reference overlay.
   - Per-frame rendering work MUST scale only with visible rows and columns.
3. **Keyboard-Only & Existing Blood Text-Editing Controls:**
   - Route keyboard events directly into `src/ui/state/handle_key(...)`.
   - Use existing Blood UI text-editing controls for the cell editor overlay, `:` command bar, and `/` search bar so text selection and IME composition work natively without reimplementing text editing from scratch.
   - NO mouse/pointer handlers, NO ribbons, NO toolbars, NO right-click menus, NO native OS file dialogs.
4. **Semantic Accessibility:**
   - Expose the grid as a single logical focus target (not a tab stop per cell) with assistive-technology properties for the active cell's address, display value, formula/input, position, and current mode.
5. **External-Change Detection Prompt:**
   - Poll/check via `src/effects/` (`has_external_change`) on focus/save; when an external disk change is detected, surface a keyboard-driven reload (`:e!`) or overwrite (`:w!`) prompt via status/command feedback rather than silently discarding either side's work.

## Acceptance Criteria
- Application compiles and launches cleanly on Windows with zero mouse/pointer handlers and zero `"Excel"` naming.
- Automated tests verify snapshot-to-view binding, keyboard event routing, accessibility state exposure for active cell/mode, and external-change prompt wiring (using mock effects where windowless).
- Build and test suite pass with 0 warnings/failures.
- Append handoff entry to `HANDOFF_LOG.md`.
