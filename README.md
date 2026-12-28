<div align="center">

<img src="assets/hemogrid.png" alt="Hemogrid" width="112">

# Hemogrid

**A local-first, keyboard-only, agent-first spreadsheet built in [Blood](https://blood-lang.org).**

[Quick Install (Windows)](#quick-install-windows) · [Demo & Benchmarks](#finance-team-demo--benchmarks) · [Headless CLI](#headless-hemo-cli) · [Keyboard Reference](#keyboard-reference) · [Build from Source](#build-from-source)

<br>

<img src="assets/screenshot-income-statement.png" alt="Hemogrid running a 5-sheet linked 3-statement financial model with SEC formatting" width="900">

*Hemogrid rendering the flagship 5-sheet linked 3-statement + DCF model (`examples/acme_3statement_model.grid`) with `align:center-across` SEC headers, `indent:1` hierarchies, double accounting underlines, and live cross-sheet formulas.*

</div>

---

## Why Hemogrid?

- **Built 100% in [Blood](https://blood-lang.org)** (`anomalyco/blood`) — one native executable (`hemo.exe`) with zero runtime dependencies, from the calculation engine and native desktop UI to one-way `.xlsx` deliverable export.
- **Plain-text `.grid` (`hemo 1`) workbooks** — UTF-8, human- and LLM-readable, 1-line Git diffs, atomic saves, and revision-conflict protection (zero silent corruption or stale caches).
- **Agent-first headless CLI (`hemo`)** — structured JSON `check`, `read --compact`, cross-sheet `inspect`/`explain`, atomic `--stdin`/`--script` batching, and `hemo capabilities` (49 functions incl. `NPV`/`IRR`/`PMT`/`XLOOKUP`/`DIV`, 36 commands, 27 SEC/Wall Street format tokens).
- **Fast & lightweight** — cold-loads and recalculates the 5-sheet, 645-cell, 440-formula demo model in **~33 ms** (~8 MB RAM), and a 100,000-cell / 25,250-formula workbook in **~0.6 s**.
- **Keyboard-only, Vim-inspired UI** — modal navigation, Formula Point Mode (`F2`/`F4`), `:freeze` panes, `align:center-across` (no merged cells), double accounting underlines, and one-way `.grid → .xlsx` export for external stakeholders.

The UI, command layer, engine, and CLI all dispatch through one command registry and one calculation engine (`src/engine/`, `src/commands/`). No calculation, formatting, or reference-translation logic is duplicated in `src/cli/` or `src/ui/`.

## Quick Install (Windows)

1. **Download & extract the `.zip`:**
   - Download the Hemogrid `.zip` archive (from Releases or **Code → Download ZIP**) and extract it to a permanent folder (for example `C:\Hemogrid`).
2. **Build binaries *(only needed if you downloaded a source `.zip` without `hemo.exe` / `Hemogrid.exe`)*:**
   - Requires the [Blood](https://github.com/anomalyco/blood) 0.0.19 toolchain (`blood.exe` on PATH, in `BLOOD_EXE`, or at `%USERPROFILE%\blood-win\blood.exe`):
   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1 -Release
   ```
3. **Install desktop shortcuts & `.grid` file association (per-user, no Administrator/UAC prompt):**
   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts/install-desktop.ps1
   ```
   This creates Start Menu and Desktop shortcuts for **Hemogrid** and associates `.grid` files with `Hemogrid.exe` (writing only `%APPDATA%`, your Desktop folder, and `HKCU:\Software\Classes`).
4. **Launch:**
   - Double-click **Hemogrid** on your Desktop/Start Menu, or double-click `examples\acme_3statement_model.grid` to explore the 5-sheet linked 3-statement + DCF demo right away!
   - Press `?` inside the app for the searchable Key Reference drawer (`Ctrl+O` / `Ctrl+F` open the full HTML Shortcuts and Functions cheat sheets).

Installer options: `-NoDesktop` skips the Desktop shortcut, `-NoFileAssoc` skips the `.grid` file association, and `-Uninstall` cleanly removes the shortcuts and `HKCU` registry keys.

## Build from Source

With a Windows-native Blood 0.0.19 toolchain (`blood.exe` on PATH, in `BLOOD_EXE`, or at `%USERPROFILE%\blood-win\blood.exe`), run from the repository root:

```powershell
blood.exe check                                            # ok: check
blood.exe lint                                             # ok: 0 lint findings
blood.exe test                                             # 0 failed, 0 skipped
blood.exe build cli.main -o hemo.exe --release --opt 3 --lto thin
```

For Linux/WSL Blood 0.0.19 builds (when `.blood/pkgs` sits on a Windows DrvFs mount, bind-mount a Linux-side package directory first):

```bash
wsl -d Ubuntu -e bash -lc '
export PATH="$HOME/.blood/bin:$PATH"
cd /mnt/c/Users/rober/OneDrive/Documents/blood_excel
mkdir -p /tmp/hg_pkgs && sudo mount --bind /tmp/hg_pkgs .blood/pkgs
blood pkg fetch            # first run / after package.lock changes
blood check                # ok: check
blood lint                 # ok: 0 lint findings
blood test                 # 0 failed, 0 skipped
blood build cli.main -o hemo --release --opt 3 --lto thin
'
```

Notes:

- Plain `blood build` also exits 0 and produces the default artifact `cli` (the manifest entry is `cli.main`). Use `-o hemo.exe` (or `-o hemo`) to name the executable.
- Native UI build: the same binary compiles both the headless CLI and the desktop window shell. Launch the GUI with `.\hemo.exe ui` or `.\hemo.exe ui examples\acme_3statement_model.grid`. All other invocations are headless CLI commands.
- `scripts/build-windows.ps1 -Release` compiles both `hemo.exe` (`--release --opt 3 --lto thin`) and `Hemogrid.exe` (the GUI-subsystem launcher with the embedded Hemogrid icon so no console window appears on launch).

## Automated native UI tests (WinApp CLI)

The keyboard-only native window shell is tested end-to-end by `tests/winapp/`. Install the WinApp CLI, then run the suite from the repository root in an unlocked interactive Windows desktop session (the harness sends foreground keyboard input, so locked desktops and non-interactive sessions cannot receive it):

```powershell
winget install Microsoft.winappcli --source winget
powershell -ExecutionPolicy Bypass -File tests/winapp/run_winapp_tests.ps1
```

Options: `-Build` builds `hemo.exe` first via Blood (`blood build cli.main -o hemo.exe`), `-Filter <text>` runs only matching `NN_*.ps1` files (for example `-Filter 04_commands_menus_overlays`), and `-CaptureScreenshots` saves step screenshots under `tests/winapp/artifacts/<timestamp>/`. Each test uses an isolated temporary `.grid` workbook, drives keyboard input only, verifies results through `hemo.exe check`/`read` and canonical file contents, and stops its session in `finally`; the runner reports and cleans up any orphan `hemo.exe` processes.

## `.grid` (`hemo 1`) workbook format

A minimal valid budget workbook (canonical ordering is one declaration per line; load accepts any order):

```text
hemo 1
sheet "Budget"

A1: text "Monthly budget"
A2: text "Rent"
B2: number 1200
A3: text "Food"
B3: number 350.5
A4: text "Total"
B4: formula "=SUM(B2:B3)"
A5: text "Tax rate"
B5: number 0.2
A6: text "With tax"
B6: formula "=B4*(1+B5)"
format A1 bold
format B2:B4 currency
format B6 currency
width A 24
height 1 30
```

- Header: first non-empty line must be `hemo 1`; other versions fail with `E_UNSUPPORTED_VERSION`.
- Declarations: `sheet "<name>"`, `<A1>: text|number|bool|formula "<value>"`, `format <A1|Range> <token>`, `width <Col> <u16>`, `height <Row> <u16>`. Blank lines are ignored; `#` comments are ignored on load and not preserved.
- Format tokens: number/date formats `general`, `number`, `number:<0-255>`, `currency`, `percent`, `percent:<0-255>`, `accounting`, `accounting:<0-255>`, `comma`, `comma:<0-255>`, `date:iso`, `date:us`, `date:my`; style properties `bold`, `italic`, `align:left|center|right|center-across`, `indent:0-4`, `border:none|top|bottom|subtotal|total`, `fg:#RRGGBB`, `fill:#RRGGBB`. Accounting/comma formats render negatives in parentheses (`(1,250)`) and zeros as `-`, with thousands separators; `date:*` renders 1900-epoch serial dates (`2026-12-31`, `12/31/2026`, `Dec-26`); `border:subtotal` and `border:total` give single subtotal rules and double-underline totals; `align:center-across` centers a heading across adjacent cells without merged cells; `fg` sets text color. Coalesced ranges are written canonically per property token.
- Formulas: use spreadsheet-compatible syntax with A1 references, ranges, operators and the documented function set. `DIV(numerator, denominator, [fallback])` is safe division: a zero denominator, error operand or non-numeric operand returns `fallback` (default `0`) instead of `#DIV/0!`/`#VALUE!`; the optional fallback expression is evaluated lazily only when needed (for example `=DIV(B8,B6)` keeps margin cells at `0.0%` when revenue is zero).
- Multiple sheets: each `sheet "<name>"` line opens a sheet section; the following cell/format/width/height declarations belong to that sheet until the next `sheet` line. Sheet names are unique (ASCII case-insensitive) and matched case-insensitively. Cross-sheet formulas use `Sheet2!A1` or quoted names such as `'Q1 Budget'!A1:B5` (including inside functions like `=SUM(Sheet1!A1:A2)`).
- Strings use `\\`, `\"`, `\n`, `\r`, `\t` escaping. Computed values are never written; canonical save omits blank cells, sorts cells/formats by `(row, col)`, widths by column and heights by row, writes sheets in index order separated by a single blank line, and uses LF endings.
- Limits: grid is `A1:XFD1048576`; `MAX_RANGE_CELLS = 100000` caps `format` and `paste` ranges/areas (`E_RANGE_TOO_LARGE`). Formula AST depth is 64.

## Headless `hemo` CLI

All machine-readable JSON goes to stdout; failures also emit a diagnostics JSON envelope on stderr.

```text
hemo check <file>
hemo read <file> [--range A1:D20] [--sheet <name|index>] [--compact]
hemo inspect <file> <A1> [--sheet <name|index>]
hemo explain <file> <A1> [--sheet <name|index>]
hemo mutate <file> --cmd "set B2 1200" [--cmd "..."] [--force]
hemo mutate <file> --stdin [--force]
hemo mutate <file> --script <path> [--force]
hemo format <file>
hemo import <csv> <file>
hemo export <file> <csv> [--sheet <name|index>]
hemo export-xlsx <file> <out.xlsx>
hemo capabilities
```

- `--sheet <name|index>` selects the target sheet by case-insensitive name or 1-based index for `read` (summary or `--range`), `inspect`, `explain` and `export`; an unknown sheet fails with `E_SHEET_NOT_FOUND` (exit 1).
- `check` and `read` summaries report the active `sheet`, `sheets` count and `sheet_names` list; `check` totals cells/formulas and diagnostics across all sheets.
- `read --compact` shrinks `--range` output: each cell keeps `addr`, `display` and a primitive `value` (number/string/bool/`null`, or `{"error":"#..."}` for errors), adding `formula` only for formula inputs, `error` only for errors and `style` only when the resolved style differs from the default. Without `--compact`, output is byte-for-byte identical to the full cell shape; with `--compact` and no `--range`, the summary payload is unchanged.
- `mutate` accepts only `set`, `clear`, `copy`, `paste`, `undo`, `redo`, `format`, `width`, `height`, `goto`, the structural commands `row-insert`, `row-delete`, `col-insert`, `col-delete` and the sheet commands `sheet`, `sheet-new`, `sheet-rename`, `sheet-delete`, `sheet-next`, `sheet-prev`; other commands fail with `E_COMMAND_REJECTED`. It writes once atomically after all commands succeed and checks the file revision first (use `--force` to overwrite an external change).
- `mutate --stdin` reads newline-delimited commands from standard input; `mutate --script <path>` reads them from a text file. Lines are split on `\n` (trailing `\r` stripped), trimmed, and blank lines or lines starting with `#` are ignored; the remaining lines run in order as one atomic transaction. `--stdin`/`--script` cannot be combined with each other, with duplicate `--stdin`/`--script`, or with `--cmd`; an empty resulting command list fails with `E_CLI_USAGE` (exit 2) without touching the file.
- `capabilities` (no file argument; pure, no file I/O) returns a JSON manifest: `cli_schema_version`, `hemo_format_version`, `limits` (`max_ast_depth`, `max_range_cells`, `max_col`, `max_row`), `functions` (name, min/max arity from `eval.function_specs()`), `commands` (name, usage, help, `mutate_allowed` from the central command registry) and `format_tokens`.
- `format` rewrites canonically with a revision check and refuses workbooks with recalculation diagnostics.
- `export-xlsx <file> <out.xlsx>` writes a one-way OOXML `.xlsx` deliverable atomically for all sheets (live formulas with cached values, supported number/date formats, fonts, fills, alignment, borders, column widths and row heights). It refuses workbooks with parse or recalculation diagnostics (exit 1, nothing written), reports missing files or write failures as I/O errors (exit 3), and returns `data` `file/xlsx/sheets/cells/formulas/bytes`.

Exit codes:

| Code | Meaning | Diagnostic examples |
|---|---|---|
| `0` | Success | — |
| `1` | Validation, formula, engine or command error | `E_CIRCULAR_REF`, `E_FORMULA_SYNTAX`, `E_COMMAND_REJECTED`, `E_UNKNOWN_COMMAND`, `E_UNSAVED_CHANGES` |
| `2` | CLI usage error | `E_CLI_USAGE` (missing/unknown subcommand, bad flag/positional/`--range`/address) |
| `3` | I/O or revision conflict | `E_REVISION_CONFLICT`, `E_FILE_NOT_FOUND`, `E_IO`, `E_UTF8` |

Stdout envelope (always one JSON line):

```json
{"schema_version":1,"command":"read","ok":true,"data":{}}
```

Stderr diagnostic envelope (failure only):

```json
{"schema_version":1,"ok":false,"diagnostics":[{"code":"E_CIRCULAR_REF","message":"Circular dependency detected","cell":"B3"}]}
```

`data` shapes per subcommand: `check` reports `file/valid/sheet/sheets/sheet_names/cells/formulas/diagnostics`; `read` reports a summary (`sheet`, `active_sheet`, `sheets`, `sheet_names`, `dimensions`, `cells`, `diagnostics`) or `--range` cells with `addr/input/value/display/style/error` (compact cells with `--compact`: `addr/display/value` plus optional `formula/error/style`); `inspect`/`explain` return the semantic command payloads; `mutate` returns `file/commands/mutations_applied/forced/revision/results`; `format` and `import`/`export` return the target path, counts/bytes and new `revision` (`content_hash`, `size`, `mtime_ns`); `export-xlsx` returns `file/xlsx/sheets/cells/formulas/bytes`; `capabilities` returns the schema versions, limits, functions, commands and format tokens manifest.

## Keyboard reference

Hemogrid has five modes: **Normal** (initial), **Insert**, **Visual**, **Command** and **Search**. No workflow uses a pointer. `?` opens the searchable multi-column Key Reference drawer; `:` opens the command line with Tab completion.

- **Normal:** `h j k l` / arrows move; `gg` goes to A1; `G` goes to the last populated row; `Home`/`End` go to column A / last populated column; `PageUp`/`PageDown` scroll a viewport page. `gt` switches to the next sheet and `gT` to the previous sheet (each sheet remembers its active cell and viewport). `i` or `Enter` enters Insert on the active cell. `v` enters Visual. `y` copies, `d` clears contents (never rows/columns), `p` pastes with the top-left at the active cell. `u` undoes, `Ctrl+r` redoes. `Ctrl+c` clears status.
- **Insert:** ordinary typing edits the cell using Blood's text field control. `Esc` commits the edit and returns to Normal; `Ctrl+c` cancels the edit. `Enter`/`Shift+Enter` commit and move down/up; `Tab`/`Shift+Tab` commit and move right/left. An invalid formula is rejected atomically with an error status.
- **Visual:** motions extend a rectangular selection. `y` copies, `d` clears, `:` runs a command with the selection as target (e.g. `:format currency`, `:clear`), `v` or `Esc` leaves Visual.
- **Command:** `:` opens the command line. `Tab` completes command names, format arguments and sheet names (`:sheet ` / `:sheet-delete `); `Enter` executes; `Esc`/`Ctrl+c` cancels. In Command mode, `Ctrl+B` opens Windows Explorer's Save or Open dialog for file commands (`:w`, `:w!`, `:e`, `:e!`, `:import`, `:export`, `:export-xlsx`), inserts the quoted path into the command line and shows a right-aligned `Ctrl+B: Browse` hint inside the command bar; press `Enter` to run the populated command or `Esc` to cancel. Cancelling the dialog leaves the command line unchanged. Commands: `w [path]`, `w! [path]`, `e [path]`, `e! [path]`, `q`, `q!`, `import <csv>`, `export <csv>`, `export-xlsx <xlsx>`, `goto <A1>`, `set <A1> <value|formula>`, `clear [range]`, `copy [range]`, `paste [A1]`, `undo`, `redo`, `format <range> <token>`, `width <Col> <u16>`, `height <Row> <u16>`, `row-insert [row] [count]`, `row-delete [row] [count]`, `col-insert [col] [count]`, `col-delete [col] [count]`, `inspect <A1>`, `explain <A1>`, `help [command]`, `gridlines [on|off]`, `freeze [A1]`, `unfreeze`, `sheet [name|index]`, `sheet-new [name]`, `sheet-rename <name>`, `sheet-delete [name|index]`, `sheet-next`, `sheet-prev`, `docs [shortcuts|functions]`. `:row-insert`/`:row-delete` and `:col-insert`/`:col-delete` insert or delete rows/columns on the active sheet (defaulting to the active cell's row/column and count 1), shifting cells and rewriting same-sheet and cross-sheet formula references in the engine. `:w` refuses to overwrite an external change; `:w!` forces. `:gridlines` toggles cell gridlines; `:gridlines on`/`:gridlines off` sets them explicitly (a view preference, not a persisted workbook edit). `:freeze [A1]` pins rows above and columns left of `A1` (default active cell; `:freeze B6` pins rows 1-5 and column A) and `:unfreeze` clears frozen panes; both are view-only preferences, perform no workbook mutation or dirty marking, and are rejected by headless `hemo mutate` with `E_COMMAND_REJECTED`. `:sheet` lists sheets or switches to the named/indexed sheet; the `:sheet-*` commands create, rename, delete and cycle sheets. `:docs [shortcuts|functions]` opens the local HTML reference guide in the system browser (no argument or `shortcuts` opens `shortcuts.html`; `functions` opens `functions.html`); it performs no workbook mutation or dirty marking and is rejected by headless `hemo mutate` with `E_COMMAND_REJECTED`.
- **Search:** `/` searches displayed values and formula sources; `Enter` jumps to the first match; `n`/`N` cycle matches; `Esc`/`Ctrl+c` cancels.
- **Help drawer:** `?` opens the multi-column Key Reference drawer over the grid, with `NAVIGATION`, `EDITING & VISUAL`, `SHEETS & VIEW` and `COMMANDS & MODES` columns, an opaque panel background, a filter box, a live match counter (`shown / total`) and `Ctrl+O`/`Ctrl+F`/`Esc` hints in the header. Typing filters entries live; `Backspace` edits the filter; `Esc`/`Ctrl+c` closes it. While the drawer is open, `Ctrl+O` opens `shortcuts.html` and `Ctrl+F` opens `functions.html` in the system browser; the same guides open through `:docs [shortcuts|functions]` (default `shortcuts`) or Help → Shortcuts Guide (HTML) / Functions Guide (HTML). Opening a guide is a keyboard-invoked external effect (it never modifies the workbook) and the in-app drawer remains the primary reference.
- **External changes:** a file changed on disk prompts for an explicit reload (`:e!`) or forced overwrite (`:w!`); the prompt appears in the status/overlay area and on focus/tick polling.
- **Top menu bar:** `F10` or `Ctrl+f`, `Ctrl+e`, `Ctrl+v`, `Ctrl+s`, `Ctrl+h` (and `Alt+f/e/v/s/h` where the host delivers Alt chords) open the File, Edit, View, Settings and Help menus from Normal or Visual mode. The Help menu lists Key Reference, Command Help, Shortcuts Guide (HTML) and Functions Guide (HTML). While open, `Left`/`Right` or `h`/`l` switch sections, `Up`/`Down` or `k`/`j` move the highlight with wrapping, `Enter` runs the item or prefills the command line, and `Esc` or `Ctrl+c` closes the menu without discarding your selection. View → Gridlines toggles `[x]`/`[ ]`; File → Open prefills `:e `. View also offers New Sheet, Next Sheet (`gt`), Prev Sheet (`gT`), Rename Sheet... (prefills `:sheet-rename `), Delete Sheet, Freeze Panes and Unfreeze Panes at the end of its item list. Edit also offers Insert Row, Delete Row, Insert Column and Delete Column at the end of its item list. File appends Export XLSX... at the end of its item list (prefills `:export-xlsx `) while preserving the existing File item indices.

### Formula Bar and Formula Point Mode

- **Formula Bar:** always visible directly beneath the top menu bar and above the grid. In Normal/Visual/Command/Search it shows the active cell address (or Visual selection range such as `A1:C3`) in the name box and the active cell's raw input/formula in the `fx` area; its border is accented while editing. In Insert mode it hosts the live cell editor field in place with no vertical layout jump.
- **Formula Point Mode:** while editing a formula (buffer starts with `=`), pressing `Left`/`Right`/`Up`/`Down`/`PageUp`/`PageDown` after `=`, `(`, `,`, `:`, or an operator (`+`, `-`, `*`, `/`, `&`, `<`, `>`, `^`) picks a cell reference at the grid cursor and scrolls the viewport to follow it.
  - `Shift+Arrows` (and `Shift+PageUp`/`Shift+PageDown`) extends the pick to a cell range such as `A1:A5`.
  - `F4` cycles absolute `$` markers while picking: `A1` -> `$A$1` -> `A$1` -> `$A1` -> `A1` (and the same sequence for range endpoints, e.g. `A1:A3` -> `$A$1:$A$3`).
  - `F2` toggles Point mode manually: it starts picking at the active cell after `=`, `(`, `,` or an operator, or leaves Point mode while keeping the inserted reference for ordinary text-cursor editing.
  - Typing any operator or delimiter (`)`, `,`, `+`, etc.) accepts the current reference and resumes ordinary formula entry; `Ctrl+c` cancels the whole edit.
  - Picked cells/ranges are highlighted with a cyan border and tint, the formula bar border and `fx` badge turn cyan, and the status line includes `ref=<range>`. Plain text edits and string literals never trigger Point mode.

## Finance-Team Demo & Benchmarks

- **Flagship 5-sheet 3-Statement + DCF Demo (`examples/acme_3statement_model.grid`):** A 7-year (`FY24A`–`FY30E`), 645-cell, 440-formula linked corporate financial model (`Assumptions`, `IncomeStatement`, `BalanceSheet`, `CashFlow`, `DCF`) with SEC Regulation S-X formatting, `DIV()` margin resilience, 5×5 WACC × Growth sensitivity grid, and Balance Sheet tie-out (`-` across all 7 years). See `examples/README.md`:
  ```powershell
  .\Hemogrid.exe examples\acme_3statement_model.grid
  powershell -ExecutionPolicy Bypass -File examples/verify_demo.ps1
  python examples/verify_xlsx_export.py
  ```
- **Performance & Agent Benchmarks (`benchmarks/`):**
  - `benchmarks/compare_spreadsheets.ps1` benchmarks release `hemo.exe` against `openpyxl` and desktop COM across W1–W4 (cold load, mutate, peak RAM, CPU, file size, XML bloat, token footprint, and 4/4 reliability checks).
  - `benchmarks/finmodel_bench/` provides the 5-tier agent evaluation suite (`T1`–`T5`), automated graders (`grade.py`), `--self-test`, `--grade-only`, and an OpenAI-compatible LLM runner (`run_agent_eval.py`).

## Native UI and current limitations

The native window shell is a thin Blood view over the windowless state machine (`hemo_ui.state`) and presentation model (`hemo_ui.native`). Draw reads only `FrameView`/`ViewportSnapshot`; keys route through `dispatch_host_key` into the state machine; Insert/Command/Search/Help text entry uses Blood field controls bound to state-owned buffers. A keyboard-only top menu bar (`src/ui/native/menubar.blood`) dispatches every entry through existing semantic commands or the shared Command/Search/Help modes. A dedicated top Formula Bar directly beneath the menu bar shows the active cell address (or Visual selection range) and raw input/formula in every mode and hosts the live cell editor field in Insert mode. A compact keyboard-only sheet tab bar above the status line shows each sheet (active tab highlighted with an accent border) plus the `gt / gT | :sheet-new` hint; the status line shows the active sheet name as `[MODE] Sheet!Cell`, and the grid accessibility value uses `Sheet!Cell` addresses. Accessibility exposes one logical grid node with the active address, value, input/formula, mode and selection in its value string.

Build/launch entry note (Blood 0.0.19): the compiler grants program-root capabilities (default effect layers and `provide { ui.WindowHost }`) only to the manifest entry. The manifest therefore uses `entry: "cli.main"`; `src/cli/main.blood` serves the CLI and launches the native shell (`src/ui/native/app.blood`, `hemo_ui.native.run_native`) via `hemo ui [file]`.

Current MVP limitations:

- No cut/autofill, merged cells (use `align:center-across`), tables, named ranges, dynamic arrays or array formulas.
- No charts, pivots, images, comments, conditional formatting, custom fonts or rich text beyond number/date formats (including accounting, comma, flexible percent decimals and dates), bold, italic, alignment (including center-across), indentation, `fg`/`fill` colors and semantic border presets (`top`, `bottom`, `subtotal`, `total`).
- No XLSX import or round-trip interchange (one-way `:export-xlsx` / `hemo export-xlsx` deliverable export is supported), macros, scripting, iterative calculation or volatile functions (`RAND`, `NOW`, `INDIRECT`, `OFFSET`). CSV interchange carries values only.
- Live Windows native desktop execution is verified end-to-end by the 10-script WinApp CLI suite (`tests/winapp/01..10*.ps1`). Screen-reader accessibility is currently limited by Blood 0.0.19's single-value View API, and Blood 0.0.19 `ui` does not yet expose an italic font face (`style.italic` is preserved in `.grid`, JSON, and `.xlsx` export).
- `blood-lint.json` allows `unwired_export` (some public test/API helpers have no production callers in Blood 0.0.19) and the advice rule names emitted only by fetched `ui.*`/`abi` dependency packages (`bool_param_flag`, `indexed_for_mut`, `large_copy_struct`, `manual_for_else`, `needless_clone`, `silent_try_discard`, `swappable_str_params`, `ui_hoisted_style`, `unmarked_copy`). The project sources are clean for those rules; remove dependency allowances when upstream packages are fixed or scoped lint exclusion is available.

## License

Hemogrid is licensed under the [MIT License](LICENSE). Built with Blood (`anomalyco/blood`, MIT License — see [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)).
