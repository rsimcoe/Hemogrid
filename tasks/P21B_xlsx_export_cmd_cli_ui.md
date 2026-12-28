# Task P21B: `:export-xlsx`, `hemo export-xlsx`, `Ctrl+B` Browse & `File` Menu Wiring

## Objective
Wire `codec.export_xlsx` and `effects.write_bytes_atomic` (from `P21A`) through Hemogrid's single semantic command layer (`src/commands/commands.blood`), headless CLI (`src/cli/main.blood`), and keyboard-only native UI (`src/ui/native/`), updating contracts and documentation.

## Prerequisites
- Task `P21A` completed and verified (`blood.exe check`, `lint`, `test` all pass).

## Allowed Files
- `src/commands/commands.blood` (register `export-xlsx <xlsx-path>`, bringing command count `35 -> 36`, `mutate_allowed: false`, plus shared `export_xlsx_bytes(engine)` helper)
- `src/cli/main.blood` (add `hemo export-xlsx <file.grid> <out.xlsx>` subcommand)
- `src/ui/native/app.blood` (wire `export-xlsx ` into `command_browse_spec` for `Ctrl+B` Explorer browse with `.xlsx` filter)
- `src/ui/native/menubar.blood` (append `Export XLSX...` to the `File` menu prefilling `:export-xlsx `, preserving existing indices!)
- `src/ui/state/state.blood` (add `:export-xlsx` help entry if help entries are listed there — do NOT break any golden fixture!)
- `docs/CONTRACTS.md` (§3/§4 document `export-xlsx` command & CLI subcommand)
- `docs/PRODUCT_GUIDE.md` (§5/§9 document one-way `.grid -> .xlsx` deliverable export)
- `README.md` (document `:export-xlsx` and `hemo export-xlsx`)
- `tests/commands_test.blood`
- `tests/cli_test.blood`
- `tests/ui_native_test.blood`
- `tests/e2e/parity_test.blood`
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/eval/`, `src/codec/`, `src/engine/`, or `src/effects/`.

## Requirements

### 1. Semantic Command `export-xlsx <path>` (`src/commands/commands.blood`)
- Register `CommandKind.ExportXlsx` (`name: "export-xlsx"`, `usage: "export-xlsx <xlsx>"`, `mutate_allowed: false` like `export`).
- Validate: requires exactly 1 non-empty path argument (else `E_USAGE`).
- Shared helper `pub fn export_xlsx_bytes(e: engine.Engine) -> (Vec<u8>, u64, u64)` returning `(xlsx_bytes, total_cells, total_formulas)` across all sheets via `codec.export_xlsx(e.workbook, e.values)`.
- Writes atomically via `effects.write_bytes_atomic(path, bytes)`.
- Does NOT mutate the workbook or mark `session.dirty`.
- JSON payload: `{"xlsx": path, "sheets": wb.sheets.len(), "cells": total_cells, "formulas": total_formulas, "bytes": written_bytes}`.

### 2. Headless CLI `hemo export-xlsx <file> <xlsx>` (`src/cli/main.blood`)
- Parse `hemo export-xlsx <file> <xlsx>` (2 required non-empty positional args; unknown flags or wrong arg count -> `E_CLI_USAGE` exit 2).
- Loads `<file>` via `commands.load_outcome(file)` (note: exports all sheets in the workbook; if `out.diagnostics.len() > 0` — e.g. circular ref or syntax error — fail loudly with exit 1 instead of exporting a broken workbook, OR allow exporting? **Fail cleanly with exit 1 on parse errors, and on recalc diagnostics fail with exit 1 unless `--force` is not needed — failing on any `load_outcome` error and allowing valid workbooks matches `hemo format`!** Let's match `hemo format`: refuse workbooks with diagnostics so exported `.xlsx` deliverables are guaranteed clean!).
- Calls `commands.export_xlsx_bytes(out.engine)` and `effects.write_bytes_atomic(xlsx_path, bytes)`.
- Stdout JSON `data`: `{"file": file, "xlsx": xlsx_path, "sheets": sheets, "cells": cells, "formulas": formulas, "bytes": written_bytes}`.
- Exit codes: `0` success, `1` validation/check diagnostics, `2` CLI usage, `3` I/O error.

### 3. Native UI `Ctrl+B` Browse & `File` Menu (`src/ui/native/app.blood`, `src/ui/native/menubar.blood`)
- In `command_browse_spec` (`src/ui/native/app.blood`):
  - Match `"export-xlsx"` -> `.Some(("export-xlsx ", FileDialogRequest { kind: .Save, title: "Export XLSX Deliverable", default_path, filter_label: "Spreadsheet Workbooks", filter_ext: "xlsx" }))`.
- In `src/ui/native/menubar.blood`:
  - Append `Export XLSX...` at the end of the `File` menu (preserving all existing `File` menu indices unchanged!) prefilling `"export-xlsx "` in Command mode.

### 4. Tests & Capabilities
- `tests/commands_test.blood`: update command count (`35 -> 36`), test `:export-xlsx out.xlsx` through `MockFs` verifying `get_binary` starts with `PK\x03\x04`, payload fields, `dirty == false`, and `E_USAGE` on missing arg.
- `tests/cli_test.blood`: test `hemo export-xlsx` via `MockFs` (success + usage error exit 2 + missing file exit 3 + capabilities confirms **49 functions, 36 commands**).
- `tests/ui_native_test.blood`: test `command_browse_spec("export-xlsx ", ...)` and `File -> Export XLSX...` menu prefill.
- `tests/e2e/parity_test.blood`: update command count (`35 -> 36`).

### 5. Hygiene
- Strictly NO mouse/pointer handlers and NO `"Excel"` naming.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped; all 6 golden fixtures untouched)
- `powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1 -Release` -> exit 0
- Smoke-test `hemo.exe capabilities` (49 functions, 36 commands) and `hemo.exe export-xlsx examples/acme_3statement_model.grid <temp.xlsx>` (exit 0).
- Append handoff entry to `HANDOFF_LOG.md`.
