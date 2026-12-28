# Hemogrid Frozen Contracts (MVP v1)

This document defines the frozen interfaces between modules. Phase 1+ agents MUST NOT alter these types, grammar rules, or JSON schemas without a dedicated contract-update task.

## 1. Core Data Model (`src/model/`)

All modules share these pure, data-only types (no closures, no host effects):

- **Identifiers**
  - `SheetId`: unsigned integer index (`0` is the default active sheet for MVP).
  - `StyleId`: interned unsigned integer index (`0` = default unstyled).
  - `Col`: 0-based column index (`A` = 0, `B` = 1, ..., `Z` = 25, `AA` = 26).
  - `Row`: 0-based row index (`1` = 0, `2` = 1, ...).
- **Addresses & Ranges**
  - `CellAddr { col: Col, row: Row }`
  - `CellRef { col: Col, row: Row, abs_col: bool, abs_row: bool }` (used in formulas for `$A$1` translation)
  - `CellKey { sheet: SheetId, addr: CellAddr }` (used in dependency graphs and cross-module lookups)
  - `Range { start: CellAddr, end: CellAddr }` (normalized so `start.col <= end.col` and `start.row <= end.row`)
- **Cell Inputs & Values**
  - `CellInput`: `Empty | Text(String) | Number(f64) | Bool(bool) | Formula(String)`
  - `ErrorCode`: `Div0 (#DIV/0!) | Value (#VALUE!) | Ref (#REF!) | Name (#NAME?) | Num (#NUM!) | Na (#N/A) | Circ (#CIRC!)`
  - `Value`: `Empty | Number(f64) | Text(String) | Bool(bool) | Error(ErrorCode)`
- **Formatting & Layout**
  - `NumberFormat`: `General | Number(u8) | Currency | Percent | PercentDec(u8) | Accounting(u8) | Comma(u8) | DateIso | DateUs | DateMy`
  - `Alignment`: `Auto | Left | Center | Right | CenterAcross`
  - `BorderPreset`: `None | Top | Bottom | Subtotal | Total`
  - `Style { num_fmt: NumberFormat, bold: bool, italic: bool, fg: Option<String>, fill: Option<String>, align: Alignment, border: BorderPreset, indent: u8 }` (`Style.default()` sets `General`, `bold=false`, `italic=false`, `fg=None`, `fill=None`, `Auto`, `border=None`, `indent=0`; new fields default to those values in struct literals)
  - `NumberFormat` display semantics: `Accounting(d)` (`2` decimals when omitted) renders `$1,234.56`, `($1,234.56)`, `-`; `Comma(d)` (`2` decimals when omitted) renders `1,234.56`, `(1,234.56)`, `-`; `PercentDec(d)` renders with `d` decimals (`0.125` -> `12.5%` for `d=1`); `DateIso`/`DateUs`/`DateMy` render 1900-epoch serial dates (`46387` -> `2026-12-31`, `12/31/2026`, `Dec-26`), with negative or `> 2958465` serials displaying `#NUM!`. Existing `General`/`Number`/`Currency`/`Percent` behavior is unchanged.
- **Workbook & Sheet (Sparse)**
  - `Sheet { name: String, inputs: Map<CellAddr, CellInput>, styles: Map<CellAddr, StyleId>, col_widths: Map<Col, u16>, row_heights: Map<Row, u16> }`
  - `Workbook { sheets: List<Sheet>, active_sheet: SheetId, style_table: List<Style> }`
- **Primitive Mutations (For Automatic Undo/Redo)**
  - `PrimitiveMutation`:
    - `SetCellInput { sheet: SheetId, addr: CellAddr, input: CellInput }`
    - `SetCellStyle { sheet: SheetId, addr: CellAddr, style: StyleId }`
    - `SetColWidth { sheet: SheetId, col: Col, width: Option<u16> }`
    - `SetRowHeight { sheet: SheetId, row: Row, height: Option<u16> }`
    - `AddSheet { index: u64, sheet: Sheet }`
    - `RemoveSheet { index: u64 }`
    - `RenameSheet { sheet: SheetId, name: String }`
    - `ReplaceSheet { sheet: SheetId, data: Sheet }`
- **Diagnostics**
  - `Diagnostic { code: String, message: String, file: Option<String>, line: Option<usize>, cell: Option<CellAddr>, span: Option<(usize, usize)> }`
- **Formula AST (Frozen in `src/model/` so `src/formula/` and `src/eval/` build in parallel)**
  - `UnaryOp`: `Neg | Pos`
  - `BinaryOp`: `Add | Sub | Mul | Div | Pow | Concat | Eq | Neq | Lt | Lte | Gt | Gte`
  - `Expr`:
    - `Number(f64)`
    - `Text(String)`
    - `Bool(bool)`
    - `Error(ErrorCode)`
    - `CellRef(CellRef)`
    - `RangeRef(CellRef, CellRef)`
    - `SheetCellRef { sheet: String, cell: CellRef }`
    - `SheetRangeRef { sheet: String, start: CellRef, end: CellRef }`
    - `UnaryOp { op: UnaryOp, expr: Expr }`
    - `BinaryOp { op: BinaryOp, left: Expr, right: Expr }`
    - `FuncCall { name: String, args: List<Expr> }`

---

## 2. Native `.grid` (`hemo 1`) File Grammar (`src/codec/`)

- **Encoding:** UTF-8, LF (`\n`) on canonical save (accepts CRLF on load).
- **Header:** First non-empty line MUST be `hemo 1`. Any other version fails loudly with diagnostic code `E_UNSUPPORTED_VERSION`.
- **Blank lines & comments:** Blank lines are ignored. Lines starting with `#` are comments (not preserved on canonical save).
- **String escaping:** Double-quoted strings (`"..."`) support `\\`, `\"`, `\n`, `\r`, `\t`. Unescaped quotes or newlines inside a quoted payload fail with `E_SYNTAX`.
- **Declarations (one per line, order-independent for distinct declarations; duplicate declarations of the same target/property are last-wins):**
  - `sheet "<name>"` — declares/opens a sheet section. Multiple `sheet` declarations are allowed in one file; each opens a new sheet. All following cell, `format`, `width` and `height` declarations belong to the most recently declared sheet until the next `sheet` declaration. Single-sheet files remain valid and parse identically to previous versions.
  - `<A1>: text "<escaped>"`
  - `<A1>: number <f64>`
  - `<A1>: bool <true|false>`
  - `<A1>: formula "<escaped>"` (must begin with `=`)
  - `format <A1|Range> <general|number|number:<u8>|currency|percent|percent:<u8>|accounting|accounting:<u8>|comma|comma:<u8>|date:iso|date:us|date:my|bold|italic|align:left|align:center|align:right|align:center-across|indent:<0-4>|border:none|border:top|border:bottom|border:subtotal|border:total|fg:#RRGGBB|fill:#RRGGBB>` (`number` is shorthand for `number:0`; `accounting`/`comma` are shorthand for `accounting:2`/`comma:2`; decimals are `0-255`; `percent` remains 2-decimal `Percent` while `percent:<u8>` selects `PercentDec(u8)`; `indent` outside `0-4` fails with `E_SYNTAX`; `fg` uses the same 6-hex-digit `#RRGGBB` validation as `fill`)
  - `width <ColLetters> <u16>`
  - `height <RowNumber> <u16>`
- **Multi-sheet rules:**
  - Declarations before the first `sheet` line fail with `E_SYNTAX`.
  - A missing `sheet` declaration fails with `E_SYNTAX`.
  - An empty/invalid sheet name (invalid: empty, leading/trailing whitespace, or ASCII control characters, including newlines) fails with `E_INVALID_SHEET_NAME`.
  - Duplicate sheet names (ASCII case-insensitive) fail with `E_DUPLICATE_SHEET`.
  - Sheet names are matched ASCII case-insensitively; commands that target a missing sheet use `E_SHEET_NOT_FOUND`, and removing the last remaining sheet fails with `E_LAST_SHEET`.
  - Styles are interned canonically into `wb.style_table` across all sheets in sheet order, then `(row, col)` order within each sheet.
  - `wb.active_sheet` defaults to `0` on load and is not persisted in the file.
- **Strictness:** Unknown declarations or trailing garbage fail loudly with `E_UNKNOWN_DECL` / `E_SYNTAX`; invalid addresses carry `E_INVALID_ADDRESS` / `E_INVALID_COL` / `E_INVALID_ROW`; CSV failures use `E_SYNTAX`. Computed values are NEVER written to disk.
- **Canonical Save Order:**
  1. `hemo 1`
  2. For each sheet in `wb.sheets` index order:
     1. `sheet "<escaped name>"`
     2. Blank line
     3. Cell inputs sorted by `(row, col)` ascending (sparse: omit `Empty`)
     4. Format declarations coalesced per property token into deterministic rectangles: cells with explicit style entries are decomposed into canonical property tokens (explicit default styles emit `general`), grouped by exact token string, greedy-expanded in `(row, col)` order into maximal rectangles (single cells emit `<A1>`, contiguous rectangles emit `<A1>:<A2>`), and sorted by `(start.row, start.col, end.row, end.col, property_order)` where property order is number format -> `bold` -> `italic` -> `align:*` -> `indent:*` -> `border:*` -> `fg:*` -> `fill:*` (ties broken lexicographically by token)
     5. `width` declarations sorted by `col` ascending
     6. `height` declarations sorted by `row` ascending
  3. Subsequent sheet sections are separated by a single blank line; there are no trailing extra blank lines at EOF.
  4. A one-sheet workbook produces byte-for-byte identical output to the single-sheet canonical form.

---

## 3. Uniform Module Signatures

- **Formula Functions (`src/eval/`)**
  - Every built-in function has the uniform signature: `fn(args: List<EvalArg>, ctx: &EvalContext) -> Value`
  - `EvalArg` is either `Scalar(Value)` or `Range(Range)` so aggregation/lookup functions can iterate ranges without copying entire sheets.
- **Semantic Commands (`src/commands/`)**
  - Registered in a central table with: `name`, `usage`, `help`, `arg_spec`, `kind`, and dispatch through shared session handlers.
  - `CommandResult` returns `{ mutations_applied: u64, diagnostics: List<Diagnostic>, payload: JsonValue, hints: UiHints }`.
  - `style_json` returns the resolved style object additively: existing keys `num_fmt` (string token), `bold` (bool), `fill` (hex string or `null`), `align` (`auto|left|center|right|center-across`) plus `italic` (bool), `fg` (hex string or `null`), `border` (`none|top|bottom|subtotal|total`), and `indent` (integer `0-4`). Existing keys and their values for pre-P18B styles are unchanged; `num_fmt` now also reports `percent:<d>`, `accounting:<d>`, `comma:<d>`, `date:iso`, `date:us`, `date:my`.
  - `UiHints` carries plain-data presentation effects: `navigate: Option<CellAddr>`, `active: CellAddr`, `quit: bool`, `force_quit: bool`, `file_path: Option<str>`, `file_revision: Option<FileRevision>`, `dirty: bool`, `gridlines: Option<bool>`, `toggle_gridlines: bool`, `freeze: Option<(u32, u32)>`, and `open_doc: Option<str>` (defaults `.None` / `false` / `.None` for commands that do not affect view preferences). `freeze: .Some((rows, cols))` pins rows `0..rows` and columns `0..cols`; `.Some((0, 0))` clears frozen panes. `open_doc: .Some(filename)` requests opening a local HTML reference guide such as `shortcuts.html` or `functions.html`.
  - View-preference command `gridlines [on|off]` is available to the UI/`:gridlines` (no argument toggles; `on`/`off` sets explicitly; any other argument fails with `E_INVALID_ARG`/`E_USAGE`). It emits `gridlines`/`toggle_gridlines` hints, performs no workbook mutation, and is rejected inside headless `hemo mutate` with `E_COMMAND_REJECTED` like other view/session commands.
  - View-preference commands `freeze [A1]` and `unfreeze` are available to the UI/`:freeze`/`:unfreeze` and perform no workbook mutation or dirty marking. `freeze` freezes rows `< addr.row` and columns `< addr.col`, defaulting `[A1]` to `session.active` (for example `:freeze` on `B2` freezes row 1 and column A); invalid/extra arguments fail with `E_INVALID_ARG`/`E_USAGE`. It emits `freeze: .Some((rows, cols))` and payload `{"rows", "cols"}`. `unfreeze` clears frozen panes with `freeze: .Some((0, 0))`. Both are `mutate_allowed: false` and rejected inside headless `hemo mutate` with `E_COMMAND_REJECTED`.
  - View-preference command `docs [shortcuts|functions]` opens the local HTML reference guide: no argument (or `shortcuts`, ASCII case-insensitive) selects `shortcuts.html`, while `functions` (ASCII case-insensitive) selects `functions.html`. It performs no workbook mutation or dirty marking, emits `open_doc: .Some(filename)`, and returns payload `{"doc", "file"}` (`doc` is `shortcuts` or `functions`). Any other argument fails with `E_INVALID_ARG`; extra arguments fail with `E_USAGE`. It is `mutate_allowed: false` and rejected inside headless `hemo mutate` with `E_COMMAND_REJECTED`.
  - Deliverable export command `export-xlsx <xlsx>` requires exactly one non-empty path argument (missing, extra or empty arguments fail with `E_USAGE`), writes all sheets as a deterministic one-way OOXML `.xlsx` archive (formulas with cached values, styles and layout) atomically via `effects.write_bytes_atomic`, performs no workbook mutation or dirty marking, and returns payload `{"xlsx", "sheets", "cells", "formulas", "bytes"}`. Shared helper `commands.export_xlsx_bytes(engine)` returns `(Vec<u8>, u64, u64)` (bytes, total non-empty cells, total formulas across all sheets) via `codec.export_xlsx(engine.workbook, engine.values)`. It is `mutate_allowed: false` and rejected inside headless `hemo mutate` with `E_COMMAND_REJECTED`.
  - Diagnostic codes: `E_UNKNOWN_COMMAND`, `E_COMMAND_SYNTAX`, `E_USAGE`, `E_INVALID_ARG`, `E_INVALID_FORMAT`, `E_RANGE_TOO_LARGE`, `E_BOUNDS`, `E_NO_FILE`, `E_NO_CLIPBOARD`, `E_UNSAVED_CHANGES`; model/codec/formula/engine/effect codes propagate unchanged (including `E_CIRCULAR_REF`, `E_FORMULA_SYNTAX`, `E_PASTE_BOUNDS`, `E_BOUNDS`, `E_REVISION_CONFLICT`).
  - Limit `MAX_RANGE_CELLS = 100000`: `format` and `paste` reject ranges or areas with more cells than this before engine work with `E_RANGE_TOO_LARGE`.
  - Structural-edit commands `row-insert [row] [count]`, `row-delete [row] [count]`, `col-insert [col] [count]` and `col-delete [col] [count]` dispatch to `engine.insert_rows`/`delete_rows`/`insert_cols`/`delete_cols` on the active sheet. `row` is a 1-based row (`1..1048576`, parsed with `model.parse_row`) defaulting to the active cell's row; `col` is uppercase letters (`A..XFD`, parsed with `model.parse_col`) defaulting to the active cell's column; `count` is a positive integer defaulting to `1`. Extra arguments fail with `E_USAGE`, an invalid row/column with `E_INVALID_ROW`/`E_INVALID_COL`, a zero or non-numeric count with `E_INVALID_ARG`, and out-of-grid requests with `E_BOUNDS` (all rejections record zero mutations and do not mark the session dirty). Payloads are `{"sheet", "row", "count", "mutations_applied"}` for rows and `{"sheet", "col", "count", "mutations_applied"}` for columns; the session is marked dirty only when `mutations_applied > 0`. All four are `mutate_allowed`. Completion lists `row-` -> `row-delete`, `row-insert` and `col-` -> `col-delete`, `col-insert` deterministically.
  - Cross-sheet `inspect` / `explain` payloads (additive to existing keys): sheet-qualified references format simple identifiers `[A-Za-z_][A-Za-z0-9_]*` as `Sheet2!A1` and all other sheet names as `'Q1 Budget'!A1` with internal `'` doubled as `''`. `inspect` keeps `addr`, `input`, `value`, `display`, `error`, `style`, `style_id`, `precedents`, `ranges`, `dependents` and adds `sheet` (sheet name), `ref` (sheet-qualified cell reference), `all_precedents` (sheet-qualified direct precedents across all sheets, sorted by `(sheet, row, col)`), `all_ranges` (sheet-qualified subscribed ranges across all sheets, sorted by `(sheet, start, end)`), and `all_dependents` (sheet-qualified dependents across all sheets, sorted by `(sheet, row, col)`); same-sheet `precedents`/`ranges`/`dependents` remain unchanged. `explain` keeps `addr`, `input`, `value`, `display`, `error`, `error_origin`, `error_origin_code`, `steps`, `truncated` and adds `sheet`, `ref`, and `error_origin_ref` (sheet-qualified error origin or `null`); each step keeps `addr`, `depth`, `input`, `value`, `display`, `error` and adds `sheet` and `ref`. Cross-sheet traces traverse `CellKey` (direct precedents plus populated cells in subscribed ranges), honor `MAX_EXPLAIN_STEPS = 256` / `MAX_EXPLAIN_DEPTH = 32`, and guard cycles with a visited `CellKey` set.

---

## 4. Headless `hemo` CLI Contract (`src/cli/`)

- **Streams:** Machine-readable JSON goes to `stdout`. Structured diagnostics/errors go to `stderr`.
- **Exit Codes:** `0` = success, `1` = validation/formula/command error, `2` = CLI usage error, `3` = I/O or revision conflict error.
  - `2` uses diagnostic code `E_CLI_USAGE` (missing/unknown subcommand, malformed flags/positionals/`--range`/address, empty path).
  - `1` is used for all other diagnostics, including `E_COMMAND_REJECTED` (a command disallowed inside `mutate`), commands-layer codes, formula/codec errors and engine `E_CIRCULAR_REF` / `E_BOUNDS`.
  - `3` covers `E_REVISION_CONFLICT`, `E_FILE_NOT_FOUND`, `E_IO`, `E_UTF8` (and takes precedence when mixed). `hemo mutate` and `hemo format` write with a revision check; a stale revision fails with `E_REVISION_CONFLICT` and leaves the file untouched, while `hemo mutate --force` overwrites.
- **JSON Envelope (stdout):**
  ```json
  {
    "schema_version": 1,
    "command": "read",
    "ok": true,
    "data": {}
  }
  ```
- **JSON Diagnostic (stderr):**
  ```json
  {
    "schema_version": 1,
    "ok": false,
    "diagnostics": [
      { "code": "E_CIRCULAR_REF", "message": "Circular dependency detected", "cell": "B3" }
    ]
  }
  ```
- **MVP Subcommands:** `hemo check <file>`, `hemo read <file> [--range A1:D20] [--sheet <name|index>] [--compact]`, `hemo inspect <file> <A1> [--sheet <name|index>]`, `hemo explain <file> <A1> [--sheet <name|index>]`, `hemo mutate <file> (--cmd "..." | --stdin | --script <path>) [--force]`, `hemo format <file>`, `hemo import <csv> <file>`, `hemo export <file> <csv> [--sheet <name|index>]`, `hemo export-xlsx <file> <out.xlsx>`, `hemo capabilities`.
- **`export-xlsx` data fields and failures:** `hemo export-xlsx <file> <out.xlsx>` takes two required non-empty positional paths (unknown flags, wrong argument count or empty paths fail with `E_CLI_USAGE`, exit 2), loads `<file>` via `commands.load_outcome`, refuses workbooks with any parse or recalculation diagnostics with exit 1 leaving `<out.xlsx>` untouched, exports all sheets with `commands.export_xlsx_bytes`, and writes atomically via `effects.write_bytes_atomic`. Success payload `data` is `{"file", "xlsx", "sheets", "cells", "formulas", "bytes"}`; I/O failures (for example a missing source file or write failure) map to exit 3.
- **`mutate` structural commands:** `row-insert [row] [count]`, `row-delete [row] [count]`, `col-insert [col] [count]` and `col-delete [col] [count]` are accepted inside `hemo mutate` on the active sheet, rewriting same-sheet and cross-sheet formula references in the engine and participating in the single atomic revision-checked save; failures (`E_INVALID_ROW`, `E_INVALID_COL`, `E_INVALID_ARG`, `E_BOUNDS`) abort the whole batch and leave the file untouched.
- **`mutate` batch input:** `--stdin` reads newline-delimited commands from standard input; `--script <path>` reads them from a UTF-8 text file. Lines split on `\n` with trailing `\r` stripped, are trimmed, and blank lines and lines whose first non-whitespace character is `#` are ignored; remaining lines are executed in order as one transaction identical to `--cmd` (single atomic revision-checked write at the end; any command failure or `E_COMMAND_REJECTED` aborts the whole batch and leaves `<file>` untouched; `--force` overrides revision conflict). Usage validation (exit 2, `E_CLI_USAGE`): `--stdin` and `--script` are mutually exclusive; duplicate `--stdin` or duplicate `--script` is rejected; `--cmd` cannot be combined with `--stdin` or `--script`; an empty resulting command list (empty stdin/script, comments only or blank lines only) is rejected without touching `<file>`.
- **`capabilities` data fields:** `hemo capabilities` takes no file or options (extra args fail with `E_CLI_USAGE`, exit 2), performs no file I/O, and returns `data` with `cli_schema_version` (1), `hemo_format_version` (1), `limits` (`max_ast_depth`, `max_range_cells`, `max_col` `"XFD"`, `max_row` 1048576), `functions` (from `eval.function_specs()`: `name`, `min_args`, `max_args` nullable), `commands` (from `commands.command_specs()`: `name`, `usage`, `help`, `mutate_allowed`), and `format_tokens` (`general`, `number`, `number:<0-255>`, `currency`, `percent`, `percent:<0-255>`, `accounting`, `accounting:<0-255>`, `comma`, `comma:<0-255>`, `date:iso`, `date:us`, `date:my`, `bold`, `italic`, `align:left`, `align:center`, `align:right`, `align:center-across`, `indent:0-4`, `border:none`, `border:top`, `border:bottom`, `border:subtotal`, `border:total`, `fg:#RRGGBB`, `fill:#RRGGBB`).
- **`read --compact`:** optional flag on `read`; duplicate `--compact` fails with `E_CLI_USAGE` (exit 2). Without `--compact`, output is unchanged (byte-for-byte identical). With `--compact` and `--range`, each cell object always includes `addr`, `display`, and `value` (compact JSON primitive: number, string, bool, `null`, or `{"error":"#..."}` for error values); `formula` (the raw `=...` source) is included only when the cell input is a formula (raw `input` is omitted), `error` (`"#..."`) is included only when the cell has an error, and `style` is included only when the resolved style differs from `model.Style.default()`. With `--compact` and no `--range`, the existing summary payload is returned unchanged.
- **`inspect` / `explain` data fields (additive):** `hemo inspect <file> <A1> [--sheet <name|index>]` returns the command-layer `inspect` payload: existing `addr`, `input`, `value`, `display`, `error`, `style`, `style_id`, `precedents`, `ranges`, `dependents` plus `sheet`, `ref`, `all_precedents`, `all_ranges`, `all_dependents` (sheet-qualified strings as defined in §3). `hemo explain <file> <A1> [--sheet <name|index>]` returns the command-layer `explain` payload: existing keys plus `sheet`, `ref`, `error_origin_ref` (sheet-qualified string or `null`), and per-step `sheet` and `ref`. Existing keys and exit codes are unchanged; `--sheet` selects the queried sheet before evaluating `A1`.
- **Native launch:** the same executable also serves the graphical shell as `hemo ui [file]` (not a headless subcommand); all other invocations follow the JSON contract above.
