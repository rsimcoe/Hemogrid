# Task P9A: Multi-Sheet Contract Update, Core Model, Cross-Sheet AST & `.hemo 1` Codec

## Objective
Update the Hemogrid contract, core data model (`src/model/`), and `.hemo 1` codec (`src/codec/`) to support multiple sheets per workbook and cross-sheet formula AST nodes (`Sheet2!A1`, `'Q1 Budget'!B2:B10`), while preserving 100% backward compatibility with existing single-sheet `.hemo 1` files.

## Allowed Files
- `docs/CONTRACTS.md`
- `docs/PRODUCT_GUIDE.md`
- `src/model/core.blood`
- `src/model/ast.blood`
- `src/codec/codec.blood`
- `tests/model_test.blood`
- `tests/codec_test.blood`
- `tests/conformance/hemo_roundtrip_test.blood`
- `HANDOFF_LOG.md`

Do NOT modify `src/formula/`, `src/deps/`, `src/eval/`, `src/engine/`, `src/commands/`, `src/cli/`, or `src/ui/`.
*(Note: Adding variants to `model.Expr` and `model.PrimitiveMutation` may require exhaustive `match` arms in downstream modules if Blood enforces exhaustiveness at `blood check` time. If `blood check` reports non-exhaustive matches in downstream files, flag them clearly OR add minimal placeholder arms only if strictly necessary; prefer checking scoped files first and documenting exact downstream match sites in `HANDOFF_LOG.md` for P9B/P9C — see Verification below.)*

Wait: In Blood, `blood.exe check` compiles the entire package. Therefore, to keep the package green after P9A, if adding new enum variants to `Expr` or `PrimitiveMutation` triggers non-exhaustive `match` errors in downstream files, keep `P9A` strictly compiling by either:
- Checking whether downstream files use wildcard `_ =>` or exhaustive matches. If exhaustive matches exist in `src/formula/`, `src/eval/`, or `src/engine/`, add the minimal safe fallback arm (e.g., returning `#REF!` / no-op) ONLY where the compiler demands it and list those exact lines in `HANDOFF_LOG.md` so `P9B` and `P9C` replace them immediately.

## Requirements

### 1. Core Model (`src/model/core.blood`)
- Extend `PrimitiveMutation` with structural sheet mutations (for atomic undo/redo in P9C):
  - `AddSheet { index: u64, sheet: Sheet }`
  - `RemoveSheet { index: u64 }`
  - `RenameSheet { sheet: SheetId, name: str }`
- Add pure, deterministic helpers on `Workbook` / `model`:
  - `is_valid_sheet_name(name: str) -> bool`: rejects empty strings, leading/trailing whitespace-only names, control characters (`< 32` or `127`), or names containing `\n`/`\r`.
  - `Workbook.sheet_count(wb: Workbook) -> u64`
  - `Workbook.find_sheet_index(wb: Workbook, name: str) -> Option<u64>`: ASCII case-insensitive match against `wb.sheets[i].name`.
  - `Workbook.sheet_names(wb: Workbook) -> Vec<str>`

### 2. Cross-Sheet Formula AST (`src/model/ast.blood`)
- Extend `Expr` with two new pure-data variants (keep existing `CellRef` and `RangeRef` unchanged):
  - `SheetCellRef { sheet: str, cell: CellRef }`
  - `SheetRangeRef { sheet: str, start: CellRef, end: CellRef }`

### 3. Multi-Sheet `.hemo 1` Codec (`src/codec/codec.blood`)
- **Parsing (`parse_hemo`):**
  - Keep header `hemo 1`. Single-sheet files MUST parse identically to before.
  - Allow multiple `sheet "<name>"` declarations in one file. Each `sheet "<name>"` opens a new sheet section; all subsequent cell, `format`, `width`, and `height` declarations belong to the most recently declared sheet until the next `sheet "<name>"`.
  - Declarations before the first `sheet` line fail with `E_SYNTAX`.
  - Missing `sheet` declaration fails with `E_SYNTAX`.
  - Invalid/empty sheet name fails with `E_INVALID_SHEET_NAME`.
  - Duplicate sheet name (ASCII case-insensitive) fails with `E_DUPLICATE_SHEET`.
  - Reconstruct `wb.style_table` canonically across all sheets in sheet order, then `(row, col)` order within each sheet.
  - `wb.active_sheet` defaults to `0` on load.
- **Canonical Writing (`write_hemo`):**
  - Emit `hemo 1`.
  - For each sheet in `wb.sheets` (index `0..len-1`):
    - Emit `sheet "<escaped name>"`
    - Emit a blank line
    - Emit sorted cells `(row, col)`, sorted formats `(row, col)`, sorted `width` by `col`, sorted `height` by `row`.
    - Separate subsequent sheet sections with a single blank line (no trailing extra blank lines at EOF).
  - **Backward-compatibility invariant:** A 1-sheet workbook MUST produce **byte-for-byte identical** output to the previous single-sheet writer so all existing tests and round-trips remain unchanged.

### 4. Contract & Product Guide Sync (`docs/CONTRACTS.md`, `docs/PRODUCT_GUIDE.md`)
- Document in `docs/CONTRACTS.md`:
  - `PrimitiveMutation` sheet variants (`AddSheet`, `RemoveSheet`, `RenameSheet`).
  - `Expr.SheetCellRef` and `Expr.SheetRangeRef`.
  - Multi-sheet `.hemo 1` section grammar and canonical save order.
  - New diagnostic codes: `E_DUPLICATE_SHEET`, `E_INVALID_SHEET_NAME`, `E_SHEET_NOT_FOUND`, `E_LAST_SHEET`.
- Update `docs/PRODUCT_GUIDE.md` Section 9 to reflect multi-sheet workbooks and cross-sheet references moving from Deferred to Included.

### 5. Hygiene
- Pure data only in `src/model/` and `src/codec/` (no file I/O, clock, or stdio).
- No `"Excel"` naming anywhere in code or comments.

## Verification & Acceptance Criteria
Run on Windows (using `blood.exe` on PATH or `%USERPROFILE%\blood-win\blood.exe`):
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped)
- `blood.exe build cli.main -o hemo.exe` -> exit 0
- New tests in `tests/model_test.blood`, `tests/codec_test.blood`, and `tests/conformance/hemo_roundtrip_test.blood` cover:
  - 2-sheet and 3-sheet `.hemo 1` parse + canonical write round-trips (`parse_hemo(write_hemo(wb)) == wb`).
  - Empty second sheet round-trip.
  - Duplicate sheet name (including case-insensitive `"Budget"` vs `"budget"`) fails with `E_DUPLICATE_SHEET`.
  - Empty/invalid sheet name fails with `E_INVALID_SHEET_NAME`.
  - Cell declaration before first `sheet` line fails with `E_SYNTAX`.
  - Single-sheet canonical output remains byte-for-byte identical.
- Append handoff entry to `HANDOFF_LOG.md`.
