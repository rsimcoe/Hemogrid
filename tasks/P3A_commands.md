# Task P3A: Semantic Command Layer & Central Registry

## Objective
Implement `src/commands/` as the single table-driven command layer shared by both the interactive UI (`:` command mode) and the headless `hemo` CLI, matching `docs/CONTRACTS.md` Section 3 and `docs/PRODUCT_GUIDE.md` Section 3.5 & 7.

## Allowed Files
- `src/commands/**`
- `tests/commands_test.*`
- `HANDOFF_LOG.md`

## Requirements
1. **Table-Driven Command Registry (`docs/CONTRACTS.md` Section 3):**
   - Register every command in one central table with: `name`, `usage`, `help`, `arg_spec`, and `execute(ctx, args) -> CommandResult`.
   - `CommandResult` returns `{ mutations_applied: usize, diagnostics: List<Diagnostic>, payload: JsonValue }` (plus any UI navigation/quit/file-status hints as plain data).
2. **Command Parser, Validation & Completion:**
   - Parse command strings (with or without leading `:`), supporting quoted arguments and escaping.
   - Validate argument counts and types (A1 addresses, ranges, numbers, format tokens, file paths) and return structured `Diagnostic`s on invalid usage.
   - Provide `complete(prefix: &str) -> List<String>` for command-name and argument completion, and `help(cmd: Option<&str>)` returning structured help text.
3. **MVP Semantic Command Set:**
   Implement and register all MVP commands:
   - **File & Session:** `w` / `w!` (save / force save via effects + revision check), `e` / `e!` (open/reload), `q` / `q!` (quit, refusing if unsaved changes without `!`), `import <csv>`, `export <csv>`
   - **Navigation:** `goto <A1>`
   - **Editing:** `set <A1> <value|formula>`, `clear [A1|Range]`, `copy [A1|Range]`, `paste [A1]`, `undo`, `redo`
   - **Formatting & Layout:** `format <A1|Range> <general|number[:decimals]|currency|percent|bold|align:left|align:center|align:right|fill:#RRGGBB>`, `width <Col> <u16>`, `height <Row> <u16>`
   - **Inspection & Help:** `inspect <A1>`, `explain <A1>`, `help [command]`
4. **One Semantic Core:**
   - Dispatch all mutations through `src/engine/` transactions and all file operations through `src/codec/` + `src/effects/`. Never duplicate calculation, formatting, or codec logic.

## Acceptance Criteria
- Unit tests (using `MockFs` from `src/effects/`) cover parsing, validation errors, completion, help output, and end-to-end execution of every registered command—including revision-conflict rejection on `w` vs. overwrite on `w!`.
- Every command has non-empty `usage`, `help`, and at least one headless test.
- Zero dependencies on `src/ui/` or `src/cli/`.
- Build and test suite pass with 0 warnings/failures.
- Append handoff entry to `HANDOFF_LOG.md`.
