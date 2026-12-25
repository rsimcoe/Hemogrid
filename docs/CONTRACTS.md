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
  - `NumberFormat`: `General | Number(u8) | Currency | Percent`
  - `Alignment`: `Auto | Left | Center | Right`
  - `Style { num_fmt: NumberFormat, bold: bool, fill: Option<String>, align: Alignment }`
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
- **Diagnostics**
  - `Diagnostic { code: String, message: String, file: Option<String>, line: Option<usize>, cell: Option<CellAddr>, span: Option<(usize, usize)> }`
- **Formula AST (Frozen in `src/model/` so `src/formula/` and `src/eval/` build in parallel)**
  - `UnaryOp`: `Neg | Pos`
  - `BinaryOp`: `Add | Sub | Mul | Div | Concat | Eq | Neq | Lt | Lte | Gt | Gte`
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

## 2. Native `.hemo 1` File Grammar (`src/codec/`)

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
  - `format <A1|Range> <general|number|number:<u8>|currency|percent|bold|align:left|align:center|align:right|fill:#RRGGBB>` (`number` is shorthand for `number:0`; decimals are `0-255`)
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
     4. Format declarations sorted by `(row, col)` ascending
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
  - `UiHints` carries plain-data presentation effects: `navigate: Option<CellAddr>`, `active: CellAddr`, `quit: bool`, `force_quit: bool`, `file_path: Option<str>`, `file_revision: Option<FileRevision>`, `dirty: bool`, `gridlines: Option<bool>`, and `toggle_gridlines: bool` (defaults `.None` / `false` for commands that do not affect view preferences).
  - View-preference command `gridlines [on|off]` is available to the UI/`:gridlines` (no argument toggles; `on`/`off` sets explicitly; any other argument fails with `E_INVALID_ARG`/`E_USAGE`). It emits `gridlines`/`toggle_gridlines` hints, performs no workbook mutation, and is rejected inside headless `hemo mutate` with `E_COMMAND_REJECTED` like other view/session commands.
  - Diagnostic codes: `E_UNKNOWN_COMMAND`, `E_COMMAND_SYNTAX`, `E_USAGE`, `E_INVALID_ARG`, `E_INVALID_FORMAT`, `E_RANGE_TOO_LARGE`, `E_NO_FILE`, `E_NO_CLIPBOARD`, `E_UNSAVED_CHANGES`; model/codec/formula/engine/effect codes propagate unchanged (including `E_CIRCULAR_REF`, `E_FORMULA_SYNTAX`, `E_PASTE_BOUNDS`, `E_REVISION_CONFLICT`).
  - Limit `MAX_RANGE_CELLS = 100000`: `format` and `paste` reject ranges or areas with more cells than this before engine work with `E_RANGE_TOO_LARGE`.

---

## 4. Headless `hemo` CLI Contract (`src/cli/`)

- **Streams:** Machine-readable JSON goes to `stdout`. Structured diagnostics/errors go to `stderr`.
- **Exit Codes:** `0` = success, `1` = validation/formula/command error, `2` = CLI usage error, `3` = I/O or revision conflict error.
  - `2` uses diagnostic code `E_CLI_USAGE` (missing/unknown subcommand, malformed flags/positionals/`--range`/address, empty path).
  - `1` is used for all other diagnostics, including `E_COMMAND_REJECTED` (a command disallowed inside `mutate`), commands-layer codes, formula/codec errors and engine `E_CIRCULAR_REF`.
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
- **MVP Subcommands:** `hemo check <file>`, `hemo read <file> [--range A1:D20]`, `hemo inspect <file> <A1>`, `hemo explain <file> <A1>`, `hemo mutate <file> --cmd "..." [--force]`, `hemo format <file>`, `hemo import <csv> <file>`, `hemo export <file> <csv>`.
- **Native launch:** the same executable also serves the graphical shell as `hemo ui [file]` (not a headless subcommand); all other invocations follow the JSON contract above.
