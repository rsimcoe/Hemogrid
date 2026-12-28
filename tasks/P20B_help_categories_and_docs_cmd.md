# Task P20B: Categorized Help Entries & `:docs` Semantic Command

## Objective
Prepare the pure command and UI-state layers for:
1. **Concept B (Multi-Column "Which-Key" Help Drawer):** Categorize every entry in `key_help_entries()` into 4 clean groups (`Navigation`, `Editing`, `SheetsView`, `Commands`) and provide a pure grouping helper so the native drawer (Task `P20C`) can render all categories side-by-side without the 12-row truncation cap.
2. **HTML Guide Link-Out Command Parity (`:docs`):** Add a view-only `:docs [shortcuts|functions]` semantic command emitting a plain-data `UiHints.open_doc` hint so both the command line and the Help menu route through one shared command path (rejected in headless `hemo mutate` with `E_COMMAND_REJECTED`).

## Prerequisites
- Existing build and tests pass (`blood.exe check`, `blood.exe lint`, `blood.exe test`).
- Fully independent of `P20A` (can run in parallel with `P20A`).

## Allowed Files
- `src/commands/commands.blood`
- `src/ui/state/state.blood`
- `tests/commands_test.blood`
- `tests/ui_state_test.blood`
- `docs/CONTRACTS.md`
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/eval/`, `src/codec/`, `src/engine/`, `src/effects/`, `src/cli/`, or `src/ui/native/`.

## Requirements

### 1. `UiHints.open_doc` & `:docs` Command (`src/commands/commands.blood`)
- Extend `UiHints` with:
  ```blood
  pub open_doc: Option<str>
  ```
  Default to `.None` in `default_hints(...)` / all existing command handlers so no existing behavior changes.
- Register a new view-only command in `command_specs()` and `dispatch_command`:
  - **Name:** `"docs"`
  - **Usage:** `"docs [shortcuts|functions]"`
  - **Help:** `"Open local HTML reference guide in browser (shortcuts or functions)"`
  - **Mutate allowed:** `false` (must be rejected inside headless `hemo mutate` with `E_COMMAND_REJECTED`, matching `gridlines`, `freeze`, and `unfreeze`).
  - **Argument parsing & validation:**
    - 0 args -> target `"shortcuts"`, filename `"shortcuts.html"`.
    - 1 arg (ASCII case-insensitive):
      - `"shortcuts"` -> filename `"shortcuts.html"`
      - `"functions"` -> filename `"functions.html"`
      - anything else -> fail with `E_INVALID_ARG`
    - 2+ args -> fail with `E_USAGE`.
  - **Result on success:**
    - `mutations_applied: 0` (does NOT mark workbook dirty).
    - `hints.open_doc = .Some(filename)` (`"shortcuts.html"` or `"functions.html"`).
    - `payload`: `{"doc": "<shortcuts|functions>", "file": "<shortcuts.html|functions.html>"}`.
- Update `docs/CONTRACTS.md` §3 (`UiHints` and view-preference commands) to document `open_doc: Option<str>` and `docs [shortcuts|functions]`.

### 2. Categorized Help Entries & `pending_open_doc` (`src/ui/state/state.blood`)
- Add a plain enum in `namespace hemo_ui.state`:
  ```blood
  @derive(Copy, Eq)
  pub enum HelpCategory {
      Navigation
      Editing
      SheetsView
      Commands
  }
  ```
- Add `pub category: HelpCategory` to `HelpEntry`:
  ```blood
  @derive(Eq)
  pub struct HelpEntry {
      pub category: HelpCategory
      pub keys: str
      pub description: str
  }
  ```
- Add a display helper:
  ```blood
  pub fn help_category_title(cat: HelpCategory) -> str
  ```
  returning `"NAVIGATION"`, `"EDITING & VISUAL"`, `"SHEETS & VIEW"`, `"COMMANDS & MODES"`.
- Categorize every entry in `key_help_entries()` cleanly across the 4 categories:
  - `.Navigation`: `h j k l / arrows`, `gg / G`, `Home / End`, `PageUp / PageDown`, `/`, `n / N`, `Search: Enter`, `Search: Esc / Ctrl+c`
  - `.Editing`: `i / Enter`, `v`, `y`, `d`, `p`, `u / Ctrl+r`, all `Insert:` and `Insert (=):` entries, all `Visual:` entries
  - `.SheetsView`: `gt / gT`, `:gridlines [on|off]`, `:freeze [A1]`, `:unfreeze`, `:sheet [name|index]`, `:sheet-new [name]`, `:sheet-rename <name>`, `:sheet-delete [name]`, `:row-insert ...`, `:row-delete ...`, `:col-insert ...`, `:col-delete ...`
  - `.Commands`: `:`, `?`, `Esc`, all `Command:` entries, all `Help:` entries, plus 3 new entries:
    - `HelpEntry { category: .Commands, keys: ":docs [shortcuts|functions]", description: "Open HTML guide in browser" }`
    - `HelpEntry { category: .Commands, keys: "Help: Ctrl+o", description: "Open shortcuts.html in browser" }`
    - `HelpEntry { category: .Commands, keys: "Help: Ctrl+f", description: "Open functions.html in browser" }`
- Add a pure grouping helper:
  ```blood
  pub fn help_entries_for_category(entries: Vec<HelpEntry>, cat: HelpCategory) -> Vec<HelpEntry>
  ```
  preserving order within each category.
- Keep `help_entries_filtered(filter: str)` matching case-insensitively on `e.keys`, `e.description`, AND `help_category_title(e.category)` (so typing `"nav"` or `"sheet"` matches both entries and their category!).
- Add `pub pending_open_doc: Option<str>` to `UiState` (initialized to `.None`):
  - In `apply_command_result`: if `result.hints.open_doc` is `.Some(doc)`, set `state.pending_open_doc = .Some(doc)` (do not alter `dirty` or workbook state).
  - Add a tiny helper `pub fn take_pending_open_doc(mut state: UiState) -> Option<str>` that returns and clears `state.pending_open_doc`.

### 3. Tests
- **`tests/commands_test.blood`:**
  - `:docs` defaults to `shortcuts.html` (`hints.open_doc == .Some("shortcuts.html")`, `mutations_applied == 0`, `dirty == false`).
  - `:docs shortcuts` and `:docs FUNCTIONS` (case-insensitive) return `.Some("shortcuts.html")` / `.Some("functions.html")`.
  - `:docs unknown` fails with `E_INVALID_ARG`; `:docs shortcuts extra` fails with `E_USAGE`.
  - Command completion for `"do"` includes `"docs"`.
  - `docs` has `mutate_allowed == false` in `command_specs()`.
- **`tests/ui_state_test.blood`:**
  - All 4 `HelpCategory` values have non-empty entries in `key_help_entries()`.
  - `help_entries_for_category` partitions `key_help_entries()` without losing or duplicating any entry (sum of 4 category lengths == `key_help_entries().len()`).
  - `help_entries_filtered("ctrl+o")` finds the shortcuts HTML entry; `help_entries_filtered("navigation")` matches Navigation entries.
  - Executing `:docs functions` through `UiState` sets `pending_open_doc == .Some("functions.html")` and `take_pending_open_doc` returns it once and clears it to `.None`.
  - All existing `help_open` / `help_filter` tests continue to pass unchanged.

### 4. Hygiene
- Pure logic only — zero file I/O, process calls, or UI rendering in `src/commands/` or `src/ui/state/`.
- Strictly NO mouse/pointer handlers and NO `"Excel"` naming.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped)
- `blood.exe build cli.main -o hemo.exe` -> exit 0
- Update command count assertions in any test if `command_specs().len()` is checked (34 -> 35).
- Append handoff entry to `HANDOFF_LOG.md`.
