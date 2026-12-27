# Hemogrid Agent Guide

Hemogrid is a plain-text, local-first spreadsheet: a `.hemo` UTF-8 LF file plus a headless `hemo` CLI with versioned JSON on stdout.

## `.hemo 1` file format

```text
hemo 1
sheet "Budget"

A1: text "Item"
B1: text "Value"
A2: text "Revenue"
B2: number 2000000
C2: formula "=B2*(1+Assumptions!$B$3)"
D2: bool true
format A1:B1 bold
format B2 currency
width A 22
height 1 28
```

- First non-empty line must be `hemo 1`.
- `sheet "<name>"` starts each sheet section; following declarations belong to it. Names are unique (ASCII case-insensitive), non-empty, trimmed.
- Cells use uppercase A1 addresses (`A1`..`XFD1048576`):
  - `<A1>: text "<escaped>"`, `<A1>: number <float>`, `<A1>: bool <true|false>`, `<A1>: formula "<escaped>"` (string starts with `=`).
  - Strings escape `\\`, `\"`, `\n`, `\r`, `\t`.
- `format <A1|Range> <token>` applies one property; tokens: `general`, `number`, `number:<0-255>`, `currency`, `percent`, `bold`, `align:left|center|right`, `fill:#RRGGBB`. Range cap: `100000` cells.
- `width <Col> <u16>`, `height <Row> <u16>`.
- Blank lines and `#` comment lines are ignored on load (comments are not saved). Load is order-independent; canonical save is deterministic (sorted declarations, coalesced format ranges, empty cells omitted, LF output, computed values never stored; CRLF accepted on load).
- Formula syntax: `=`, A1/range refs (`$A$1` absolute), cross-sheet refs `Sheet2!A1` or `'Q1 Budget'!B2:B10`, `+ - * / ^ &`, comparisons, parentheses, and functions from `hemo capabilities` (SUM, SUMIFS, INDEX, MATCH, XLOOKUP, NPV, IRR, PMT, DATE, EOMONTH, ...). Unknown functions fail loudly.
- Errors are values: `#DIV/0!`, `#VALUE!`, `#REF!`, `#NAME?`, `#NUM!`, `#N/A`, `#CIRC!` (circular dependency). Never hardcode derived outputs; write formulas so edits propagate.

## Headless `hemo` CLI

Stdout envelope: `{"schema_version":1,"command":"...","ok":true,"data":{...}}`. Failures emit a stderr diagnostics envelope: `{"schema_version":1,"ok":false,"diagnostics":[{"code":"E_...","message":"...","cell":"B2",...}]}`.

Exit codes: `0` success, `1` validation/formula/command error, `2` CLI usage error (`E_CLI_USAGE`), `3` I/O or revision conflict (`E_REVISION_CONFLICT`, `E_FILE_NOT_FOUND`, `E_IO`, `E_UTF8`).

```text
hemo check <file>                          # parse + full recalc; exit 0, diagnostics 0 when clean
hemo read <file> [--range A1:D20] [--sheet <name|index>] [--compact]
hemo inspect <file> <A1> [--sheet <name|index>]
hemo explain <file> <A1> [--sheet <name|index>]
hemo mutate <file> --cmd "..." [--cmd "..."] [--force]
hemo mutate <file> --stdin [--force]
hemo mutate <file> --script <path> [--force]
hemo format <file>
hemo capabilities
```

- `read --compact` with `--range` returns minimal cells: `addr`, `display`, primitive `value`, plus `formula` only for formulas, `error` only for errors, `style` only when non-default. Without `--range`, `--compact` returns the summary.
- `inspect` returns input, value, display, error, style, same-sheet `precedents`/`ranges`/`dependents` and sheet-qualified `all_precedents`/`all_ranges`/`all_dependents`.
- `explain` traces evaluation steps and error origin (`error_origin`, `error_origin_ref`, per-step `sheet`/`ref`), capped at 256 steps / depth 32.
- `mutate` runs commands in order as one atomic transaction, saving once with a revision check. `--stdin` reads newline-delimited commands; `--script <path>` reads them from a file; blank/`#` lines are ignored. `--stdin`/`--script` are mutually exclusive and cannot combine with `--cmd`. Any failure aborts the batch and leaves the file untouched; `--force` overwrites external changes.
- Allowed `mutate` commands: `set <A1> <value|formula>`, `clear [range]`, `copy [range]`, `paste [A1]`, `undo`, `redo`, `format <range> <token>`, `width`, `height`, `goto`, `sheet [name|index]`, `sheet-new`, `sheet-rename`, `sheet-delete`, `sheet-next`, `sheet-prev`, and structural edits `row-insert [row] [count]`, `row-delete [row] [count]`, `col-insert [Col] [count]`, `col-delete [Col] [count]`. Structural edits shift cells and rewrite same-sheet and cross-sheet formula references. Quote values containing spaces (`set A1 "Monthly budget"`).
- Inside a `mutate` stream, `sheet <name|index>` selects the sheet for following commands (e.g. `sheet Assumptions` then `set B3 0.12`).
- `capabilities` (no file) lists functions with arity, command registry, limits (`max_ast_depth`, `max_range_cells`, `max_col`, `max_row`), and format tokens. Consult it instead of guessing unsupported functions.

## Quick self-verify loop

1. Build/edit the `.hemo` file (direct text or `hemo mutate ... --stdin`/`--script`).
2. `hemo check <file>` -> must exit `0` with `diagnostics: 0`; fix parse/formula/circular errors.
3. `hemo read <file> --range <range> --sheet <name> --compact` -> verify values, formulas, styles.
4. On any error value, `hemo explain <file> <A1> --sheet <name>` -> find the origin cell (e.g. `#DIV/0!`, `#CIRC!`) and fix the root cause, not dependents.
5. Sensitivity test: copy the file, mutate a driver via `hemo mutate <copy> --stdin`, then re-run `hemo check` and read dependent outputs; verify balance tie-outs equal `0.0`.
6. All values are derived on load from inputs; never hardcode derived numbers or rely on external calc state.
