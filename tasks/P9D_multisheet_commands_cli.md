# Task P9D: Semantic Sheet Commands & Headless CLI Multi-Sheet Support

## Objective
Expose multi-sheet operations through the shared semantic command layer (`src/commands/commands.blood`) and the headless `hemo` CLI (`src/cli/main.blood`), preserving strict human/agent command parity.

## Prerequisites
- Task `P9C` completed.

## Allowed Files
- `src/commands/commands.blood`
- `src/cli/main.blood`
- `tests/commands_test.blood`
- `tests/cli_test.blood`
- `tests/e2e/parity_test.blood`
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/eval/`, `src/engine/`, or `src/ui/`.
*(Note: Adding `sheet_changed: bool` to `commands.UiHints` should be initialized to `false` in `default_hints`; check if `src/ui/state/state.blood` constructs `UiHints` literals—it only reads `result.hints`, so no UI edits should be needed.)*

## Requirements

### 1. Semantic Commands (`src/commands/commands.blood`)
- Add `CommandKind` variants and central registry entries (with clear `usage`, `help`, `arg_spec`, and Tab completion):
  - `sheet [name|index]` — switch active sheet by name (case-insensitive) or 1-based index; with no argument, return the sheet list and active sheet in the JSON payload (`{ active, active_index, sheets: [...] }`).
  - `sheet-new [name]` — create and switch to a new sheet (`engine.add_sheet`), set `session.dirty = true`, `hints.sheet_changed = true`.
  - `sheet-rename <new-name>` — rename the active sheet (`engine.rename_sheet`), set `session.dirty = true`, `hints.sheet_changed = true`.
  - `sheet-delete [name|index]` — delete the active sheet (or specified sheet) via `engine.delete_sheet`, set `session.dirty = true`, `hints.sheet_changed = true`.
  - `sheet-next` — switch to `(active + 1) % count`, set `hints.sheet_changed = true`.
  - `sheet-prev` — switch to `(active + count - 1) % count`, set `hints.sheet_changed = true`.
- Add `pub sheet_changed: bool` to `UiHints` (default `false`; set `true` whenever a command changes the active sheet or sheet list, including `e`/`e!` reload).
- Update `complete(prefix)` so:
  - All 6 new sheet commands appear in command-name completion.
  - Add optional session-aware completion helper `complete_with_session(prefix: str, session: CommandSession) -> Vec<str>` (keeping `complete(prefix)` unchanged) so `:sheet <prefix>` and `:sheet-delete <prefix>` complete actual sheet names from the open workbook.

### 2. Headless `hemo` CLI (`src/cli/main.blood`)
- **Optional `--sheet <name|index>` flag:**
  - Support `--sheet <name|index>` on `hemo read`, `hemo inspect`, `hemo explain`, and `hemo export`.
  - Resolve via `engine.find_sheet` + `engine.select_sheet`; unknown sheet returns exit code `1` with `E_SHEET_NOT_FOUND`.
  - Malformed `--sheet` (missing value or empty) returns exit code `2` with `E_CLI_USAGE`.
- **`hemo mutate` support:**
  - Allow `sheet`, `sheet-new`, `sheet-rename`, `sheet-delete`, `sheet-next`, `sheet-prev` inside `hemo mutate <file> --cmd "..."` so agents can create, switch, populate (including cross-sheet formulas!), rename, and delete sheets in one atomic transaction.
- **Structured JSON payloads:**
  - Include `sheet_names: ["Sheet1", ...]` in `hemo check` and `hemo read` summary payloads (in addition to existing `sheet` and `sheets` fields, keeping backward compatibility).
  - `hemo check` reports total `cells` and `formulas` across all sheets and surfaces diagnostics from any sheet.

### 3. Hygiene
- No duplicated calculation, parsing, or formatting logic in `src/commands/` or `src/cli/`.
- No `"Excel"` naming anywhere.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped)
- `blood.exe build cli.main -o hemo.exe` -> exit 0
- Update command-count assertions in `tests/commands_test.blood` and `tests/e2e/parity_test.blood` (from 22 to 28 commands).
- New tests in `tests/commands_test.blood`, `tests/cli_test.blood`, and `tests/e2e/parity_test.blood` verify:
  - Creating a second sheet, setting a cross-sheet formula (`=SUM(Budget!A1:A3)`), renaming, deleting + undo, and saving/reloading.
  - `hemo mutate` creating + populating two sheets with a cross-sheet formula, then `hemo read --sheet Summary`, `hemo inspect --sheet Summary A1`, `hemo check`, and `hemo export --sheet Budget`.
  - `E_SHEET_NOT_FOUND` -> exit `1`; `E_LAST_SHEET` -> exit `1`; bad `--sheet` usage -> exit `2`.
- Append handoff entry to `HANDOFF_LOG.md`.
