# Hemogrid Agent Handoff Log

Append-only log of completed agent tasks, test results, and contract questions.
Each agent MUST append an entry here before ending its session.

---

<!-- Template:
## [Task ID] - [Module Name]
- **Date / Agent:** YYYY-MM-DD / DeepSeek Flash
- **Files Created / Modified:**
  - `src/...`
  - `tests/...`
- **Tests Run:** `<command>` -> X passed, 0 failed
- **Assumptions / Contract Questions:** None (or list items for review)
-->

## [P0] - Repository Scaffolding & Frozen Core Model
- **Date / Agent:** 2026-12-22 / DeepSeek V4.1 Flash 1214 Fast
- **Files Created / Modified:**
  - `package.blood` (package `hemogrid`, entry reserved as `cli.main` for P3B)
  - `.gitignore`, `.gitattributes`, `blood-lint.json`
  - `src/model/core.blood` (identifiers/addresses, inputs/values, styles, Sheet/Workbook, `intern_style`, `PrimitiveMutation`, `Diagnostic`)
  - `src/model/ast.blood` (frozen `UnaryOp`, `BinaryOp`, `Expr`)
  - `src/model/a1.blood` (`parse_col`/`format_col`, `parse_row`/`format_row`, `parse_cell_addr`/`format_cell_addr`, `parse_cell_ref`/`format_cell_ref`)
  - `tests/model_test.blood` (10 tests)
  - `src/cli/main.blood` (minimal `cli.main` placeholder stub so plain `blood build` succeeds; **flagged for review** — technically outside the listed P0 source dirs, P3B owns/rewrites it)
  - `HANDOFF_LOG.md`
- **Tests Run:**
  - Toolchain found only inside WSL Ubuntu: `/home/rober/.blood/bin/blood`, `blood 0.0.19` (not installed on Windows PATH).
  - Inside WSL Ubuntu (after `export PATH="$HOME/.blood/bin:$PATH"` and `cd /mnt/c/Users/rober/OneDrive/Documents/blood_excel`):
    - `blood check` -> `ok: check`, 0 diagnostics/warnings
    - `blood lint` -> `ok: 0 lint findings`
    - `blood test` -> 10 passed, 0 failed, 0 skipped (`listed=10 picked=10 executed=10`)
    - `blood build` -> `ok: built cli.main -> cli`, exit 0 (all four commands exit 0)
- **Assumptions / Contract Questions:**
  - Blood has no `String`, `List`, `usize`, or plain type aliases. Mapped contract types to `str`, `Vec<T>`, and `u64` (for Diagnostic `line`/`span` positions). `SheetId`, `StyleId`, `Col`, `Row` are refined `u32` types (`Col` A-XFD = 0..16383, `Row` 1..1048576 = 0..1048575) with explicit `std.Eq`/`std.Hash` impls so they work as `Map` keys.
  - Fixed parsing bounds to A1..XFD1048576. A1 helpers accept uppercase letters only, reject leading zeros, and `parse_cell_addr` rejects `$` markers; added `parse_cell_ref`/`format_cell_ref` for absolute refs (`$A$1`) for P1A convenience. Flag for review if formula parsing should accept lowercase refs in `src/model/` or normalize in `src/formula/`.
  - `Sheet` and `Workbook` implement `std.Eq` manually (Blood `Map` has no `Eq` impl), so `parse_hemo(write_hemo(wb)) == wb` can work in P1D.
  - Extra model helpers beyond the minimum: `parse_row`/`format_row`, `parse_cell_ref`/`format_cell_ref`, `CellRef.addr`, `Range.contains`, `Style.default`, `Sheet.new`, `Workbook.new`, `Diagnostic.new`, `ErrorCode.as_str` (`#DIV/0!`, `#VALUE!`, `#REF!`, `#NAME?`, `#NUM!`, `#N/A`, `#CIRC!`). Diagnostic codes chosen for A1 errors: `E_INVALID_ADDRESS`, `E_INVALID_COL`, `E_INVALID_ROW`, `E_INVALID_REF`.
  - `Workbook.new()` creates one sheet named `Sheet1` with `style_table` seeded at index 0 with `Style.default()`; `intern_style` deduplicates by structural equality and backfills the default style if a caller hands it an empty `style_table`.
  - `blood-lint.json` allows `unwired_export` because P0 is a library with no production consumers yet; all 10 tests pass and `blood check`/`blood lint` are clean. Revisit/remove the allow once downstream modules call the model.
  - **Scaffolding assumption for review:** `src/cli/main.blood` is a trivial P0 placeholder (`namespace cli`, `pub fn main() -> u8 { 0 }`) added outside the listed P0 source directories so `package.blood`'s `entry: "cli.main"` resolves and plain `blood build` exits 0. P3B owns and must rewrite this file with the real headless `hemo` CLI; the default build artifact `cli` is gitignored.
