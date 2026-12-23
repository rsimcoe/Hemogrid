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

## [P1B] - Dependency Graph, Range Subscriptions & Cycle Detection
- **Date / Agent:** 2026-12-22 / DeepSeek V4.1 Flash 1214
- **Files Created / Modified:**
  - `src/deps/deps.blood` (`RangeSub`, `DepGraph`, `set_dependencies`, `precedents`, `dependents`, `recalc_plan`, `direct_edge_count`, `range_subscription_count`, `clear`, `is_empty`)
  - `tests/deps_test.blood` (10 tests)
  - `HANDOFF_LOG.md`
- **Tests Run:**
  - Targeted module checks (`src/deps/deps.blood`, `tests/deps_test.blood`):
    - `blood check src/deps/deps.blood tests/deps_test.blood` -> `ok: check`
    - `blood lint src/deps/deps.blood tests/deps_test.blood` -> `ok: 0 lint findings`
    - `blood test tests/deps_test.blood` -> 10 passed, 0 failed, 0 skipped
  - Package-wide: `blood check` -> ok; `blood test` -> 33 passed, 0 failed, 0 skipped; `blood build` -> ok (`cli.main -> cli`). Package-wide `blood lint` currently reports findings only in concurrently edited `src/codec/codec.blood` and `tests/formula_test.blood` (five `needless_get_cloned` advice items and one `conditional_assert` warning); zero findings in `src/deps/` or `tests/deps_test.blood`.
- **Assumptions / Contract Questions:**
  - Public API names are not frozen in `CONTRACTS.md`: `DepGraph.new()`, `set_dependencies(cell, direct_refs, range_refs)`, `precedents(cell) -> (Vec<CellAddr>, Vec<Range>)`, `dependents(cell) -> Vec<CellKey>`, and `recalc_plan(changed) -> (Vec<CellKey>, Set<CellKey>)`. P2A engine should consume these (or flag requested aliases).
  - `range_refs` have no sheet field in the frozen model, so range subscriptions are scoped to the subscriber cell's `sheet` (consistent with MVP single-sheet behavior and future sheet isolation).
  - `recalc_plan` includes the changed seed cells themselves in the affected subgraph, returns only cycle members in `circular_cells` (iterative Kosaraju SCC), and orders all non-circular affected cells (including downstream dependents of cycles) via Kahn's algorithm. Graph traversal/SCC/topo sort are fully iterative (no recursion).
  - Inspection query results are deduplicated and sorted deterministically: direct refs by `(row, col)`, ranges by normalized start/end, dependents by `(sheet, row, col)`. Formula-source order is not preserved in the dependency graph.
  - Range subscriptions are stored once per `(sheet, range, subscriber)` and never expanded to per-cell edges; `recalc_plan` finds triggered subscribers by scanning subscriptions.

## [P1A] - Formula Lexer, Parser, AST & Reference Translator
- **Date / Agent:** 2026-12-22 / DeepSeek V4.1 Flash 1214
- **Files Created / Modified:**
  - `src/formula/formula.blood` (lexer, bounded recursive-descent parser, `extract_refs`, `translate_formula`)
  - `tests/formula_test.blood` (12 tests)
  - `HANDOFF_LOG.md`
- **Tests Run:**
  - `blood check src/formula/formula.blood tests/formula_test.blood` -> `ok: check`
  - `blood lint src/formula/formula.blood tests/formula_test.blood` -> `ok: 0 lint findings`
  - `blood test tests/formula_test.blood` -> 12 passed, 0 failed, 0 skipped
  - `blood test` (package-wide at handoff) -> 57 passed, 0 failed, 0 skipped
  - `blood build` -> `ok: built cli.main -> cli`
  - Package-wide `blood check`/`blood lint` were intermittently blocked at handoff by concurrently edited `src/eval/coerce.blood` (unrelated type errors); zero findings in `src/formula/` and `tests/formula_test.blood`.
- **Public API / Assumptions / Contract Questions:**
  - `namespace formula` exports: `MAX_AST_DEPTH = 64`, `TokenKind`, `Token`, `tokenize(source) -> Result<Vec<Token>, model.Diagnostic>`, `parse_formula(source) -> Result<model.Expr, model.Diagnostic>`, `extract_refs(ast) -> (Vec<CellAddr>, Vec<Range>)`, `translate_formula(source, d_col: i32, d_row: i32) -> Result<str, model.Diagnostic>`.
  - Parser accepts formulas beginning with `=` (matching `CellInput.Formula` / codec contract) and returns the frozen `model.Expr` AST directly. Diagnostic codes used: `E_FORMULA_SYNTAX`, `E_FORMULA_DEPTH`, and model's `E_INVALID_REF`; all include byte-offset `span: Some((start, end))`.
  - Case-insensitivity per fixed decision: reference tokens (including lowercase letters) are uppercased before `model.parse_cell_ref`; function identifiers are stored canonical uppercase in `Expr.FuncCall.name`; booleans accept `TRUE`/`FALSE` in any case. Non-ref text/strings and surrounding formula text are preserved by translation.
  - `extract_refs` walks left-to-right and returns direct `CellAddr`s and normalized `Range`s (range endpoints are not also emitted as direct addresses; occurrences are not deduplicated — deps sets can dedupe).
  - `translate_formula` validates via `parse_formula`, then rewrites only reference tokens in place (preserving spacing, identifiers and string literals). Relative parts shift by `d_col`/`d_row`; `$` parts stay fixed; out-of-bounds shifts (below 0 or past XFD/1048576) replace the reference token with `#REF!`.
  - **Contract question for review:** translated formulas can contain literal `#REF!` (as required), but the frozen `model.Expr` AST has no error-literal variant and the P1A lexer/parser does not accept `#REF!` as input. P2A/P1C should confirm how a `#REF!` result is represented when a translated formula is later parsed/evaluated (likely an eval-time `Error(Ref)` path or a future AST/contract addition).

## [P1D] - `.hemo 1` Codec, CSV Interchange & TSV Clipboard
- **Date / Agent:** 2026-12-22 / DeepSeek V4.1 Flash 1214
- **Files Created / Modified:**
  - `src/codec/codec.blood` (pure `parse_hemo`, `write_hemo`, `import_csv`, `export_csv`, `parse_tsv`, `format_tsv`)
  - `tests/codec_test.blood` (21 tests)
  - `tests/conformance/hemo_roundtrip_test.blood` (4 tests)
  - `HANDOFF_LOG.md`
- **Tests Run:**
  - Scoped: `blood check src/codec/codec.blood tests/codec_test.blood tests/conformance/hemo_roundtrip_test.blood` -> `ok: check`
  - Scoped: `blood lint src/codec/codec.blood tests/codec_test.blood tests/conformance/hemo_roundtrip_test.blood` -> `ok: 0 lint findings`
  - Scoped tests: `blood test tests/codec_test.blood tests/conformance/hemo_roundtrip_test.blood` -> 25 passed, 0 failed, 0 skipped (listed=25)
  - Package-wide at handoff: `blood test` -> 58 passed, 0 failed, 0 skipped; `blood build` -> `ok: built cli.main -> cli`
  - Package-wide `blood check`/`blood lint` were blocked at handoff by concurrently edited `src/eval/coerce.blood` / `src/eval/functions.blood` (unrelated parse/type errors); zero findings in `src/codec/`, `tests/codec_test.blood` or `tests/conformance/hemo_roundtrip_test.blood`.
- **Public API / Assumptions / Contract Questions:**
  - Exported signatures (Blood params are read borrows unless marked): `parse_hemo(text: str) -> Result<model.Workbook, Vec<model.Diagnostic>>`, `write_hemo(wb: model.Workbook) -> str`, `import_csv(text: str) -> Result<model.Workbook, model.Diagnostic>`, `export_csv(sheet: model.Sheet, values: Map<model.CellAddr, model.Value>) -> str`, `parse_tsv(text: str) -> Vec<Vec<str>>`, `format_tsv(grid: Vec<Vec<str>>) -> str`. `Result` is Blood's prelude Result (no `fails` row).
  - Strict parse rules: first non-empty line must have `hemo` + version `1` (missing/wrong version -> `E_UNSUPPORTED_VERSION`; trailing tokens on header -> `E_SYNTAX`); comments are full lines starting `#` after trimming and are only recognized after the header; one `sheet` declaration is required and must be unique; declarations are accepted in any order. Addresses/columns/rows use `model.parse_cell_addr` / `parse_col` / `parse_row`, so only canonical uppercase A1 is accepted; malformed addresses propagate model codes `E_INVALID_ADDRESS` / `E_INVALID_COL` / `E_INVALID_ROW`. Other syntax failures use `E_SYNTAX`, unknown declaration keywords use `E_UNKNOWN_DECL`; all diagnostics carry 1-based `line` and cell diagnostics carry `cell`.
  - **Contract question for review:** `docs/CONTRACTS.md` §2 lists `format ... number` with no decimals although `NumberFormat.Number(u8)` and P3A's command grammar allow `number[:decimals]`. To preserve round-trips, the parser accepts `number` as `Number(0)` and also accepts `number:<0..255>`; the writer emits `number` for `Number(0)` and `number:<d>` otherwise. Confirm whether `number:<decimals>` should be frozen into §2.
  - Format declarations apply one property at a time over ranges (normalized) and compose per cell. Canonical writer emits per-cell declaration lines in fixed property order (number format, bold, align, fill) after sorting by `(row, col)`. A cell whose style equals `Style.default()` is written as `format <A1> general` so explicit default style entries round-trip. Fill colors are validated as `#` + 6 hex digits and preserved with original letter case. Conflicting declarations of the same property are resolved last-wins (not order-independent); hidden review may want an explicit conflict diagnostic if strictness is required.
  - Canonical output always emits `hemo 1`, `sheet "<escaped>"`, a blank line, then cells `(row,col)`, formats `(row,col)`, widths by `col`, heights by `row`, each line LF-terminated; computed values are never written. Numbers use `std.text.push_f64_shortest_compact` (round-trip exact; lexical form such as `1.50` canonicalizes to `1.5`).
  - **Round-trip equality assumption:** `Workbook` Eq includes `style_table`. Since `.hemo 1` has no style-table declaration, parse reconstructs `style_table` by interning encountered non-default styles in canonical sorted-cell order; unused styles or a non-canonical original style-table order cannot round-trip exactly. Tests build workbooks in canonical order. Also MVP writes/reads only the active single sheet.
  - CSV: `import_csv` parses RFC-4180 (CRLF/LF/CR record breaks, quoted commas/quotes/newlines, `""` escapes), creates the default `Workbook.new()` sheet (`Sheet1`), skips empty fields (sparse), and infers lowercase `true`/`false` -> Bool, strict numeric literals -> Number, else Text (formula-looking fields stay Text). Malformed CSV returns `E_SYNTAX` with line number. `export_csv` uses the union extent of non-empty `sheet.inputs` and non-empty `values`, formats values as shortest numbers / `true`/`false` / `ErrorCode.as_str()` / text, quotes fields containing comma, quote, CR or LF, and emits RFC-4180 `\r\n` after every record (including the last).
  - TSV: `parse_tsv` uses the same RFC-4180-style state machine with tab delimiter (lenient on malformed quotes, never panics), preserving tabs/quotes/newlines inside quoted fields; `format_tsv` emits rows joined by `\n` (no trailing newline), fields joined by `\t`, quoting only when a field contains tab, quote, CR or LF and doubling internal quotes.
  - `export_csv` formats values without style-aware display formatting (the signature only receives `values`), keeping formatting logic out of `src/codec/` per the one-semantic-core rule.

## [P1C] - Formula Evaluator & MVP Function Registry
- **Date / Agent:** 2026-12-22 / DeepSeek V4.1 Flash 1214
- **Files Created / Modified:**
  - `src/eval/eval.blood` (`ValueLookup` trait, `MapLookup`, `EvalArg`, `EvalContext<L>`, `eval_expr`, operators/coercion/lazy `IF`/`IFERROR` evaluation)
  - `src/eval/coerce.blood` (coercion helpers, ASCII case folding, wildcard matcher, UTF-8 text helpers, range geometry, documented coercion rules)
  - `src/eval/functions.blood` (table-driven registry of 26 MVP functions, uniform implementations, `SUMIF`/`COUNTIF` criteria, exact-match `VLOOKUP`, arity checks)
  - `tests/eval_test.blood` (7 tests)
  - `tests/conformance/functions_test.blood` (23 tests)
  - `HANDOFF_LOG.md`
- **Tests Run:**
  - `blood check` -> `ok: check`
  - `blood lint` -> `ok: 0 lint findings`
  - `blood test tests/eval_test.blood` -> 7 passed, 0 failed, 0 skipped
  - `blood test tests/conformance/functions_test.blood` -> 23 passed, 0 failed, 0 skipped
  - `blood test` (package-wide at handoff) -> `listed=0 picked=87 executed=0 passed=87 failed=0 skipped=0 refused=0` (all 87 tests pass, including all 30 P1C tests)
  - `blood build` -> `ok: built cli.main -> cli`
- **Public API for downstream (`namespace eval`):**
  - `pub trait ValueLookup { fn get_value(lookup: Self, addr: model.CellAddr) -> model.Value }` (no dependency on `src/engine/`).
  - `MapLookup { pub cells: Map<model.CellAddr, model.Value> }` (missing cells -> `Value.Empty`), `EvalContext<L: ValueLookup> { pub lookup: L }`, `EvalContext.new(move lookup)`.
  - `EvalArg = Scalar(model.Value) | Range(model.Range)`.
  - `eval_expr(expr: model.Expr, ctx: EvalContext<L>) -> model.Value`; recursion bounded by `MAX_EVAL_DEPTH = 256` (returns `#VALUE!`).
  - `FunctionId` (26 variants), `FunctionSpec { id, name, min_args, max_args: Option<u64> }`, `function_specs()`, `function_count()`, `find_function(name)`, `lookup_function(name)`, `call_function(id, move args, ctx)`. All built-in implementations use the uniform shape `fn_xxx<L: ValueLookup>(move args: Vec<EvalArg>, ctx: EvalContext<L>) -> model.Value`.
  - Function names are matched ASCII case-insensitively via one central uppercase table; unknown names return `#NAME?`. `IF`/`IFERROR` are lazy in `eval_expr` (untaken branch/fallback not evaluated) but are also registered and work through `call_function` with pre-evaluated args.
- **Assumptions / Contract Questions:**
  - **Argument passing:** Blood requires owned `Vec<EvalArg>` arguments to be consumed; built-ins take `move args: Vec<EvalArg>` (and `call_function` takes `move args`) as the Blood adaptation of the contract's `List<EvalArg>`.
  - **Error propagation scope:** Error operands and error cells in ranges propagate through all operators/functions left-to-right, including `COUNT`/`COUNTA` ranges (stricter than Excel, where COUNT ignores errors and COUNTA counts them). `IF` only evaluates the chosen branch; `IFERROR` lazily evaluates its fallback only on an error. Flag for review if COUNT/COUNTA should match Excel's error-ignoring/counting behavior.
  - **Coercion rules documented in `src/eval/coerce.blood`:** numeric coercion maps Empty->0, Bool->1/0, trimmed numeric Text->f64 (invalid -> `#VALUE!`, non-finite -> `#NUM!`); text coercion maps Empty->"", Bool->"TRUE"/"FALSE", Number->General-like text (integral up to 2^53 without `.0`, else `std.text.show`); bool coercion maps Empty->false, Number!=0, Text trimmed "TRUE"/"FALSE". Aggregation ranges ignore Empty/Text/Bool; scalar args numeric-coerce except COUNT ignores nonnumeric text; scalar Empty is ignored (AVERAGE empty -> `#DIV/0!`, MIN/MAX empty -> 0). Comparisons use type order number < text < bool and ASCII case-insensitive text; Empty coerces to the other operand's zero.
  - **Unicode scope:** `LEN`/`LEFT`/`RIGHT`/`MID` count UTF-8 scalar values; `UPPER`/`LOWER` and text equality/wildcard matching fold ASCII A-Z only (non-ASCII preserved). `TRIM` collapses ASCII spaces only.
  - **SUMIF/COUNTIF criteria:** support `= <> >= <= > <` prefixes and `*`/`?` wildcards over case-insensitive text; criteria and sum-range errors propagate. `SUMIF` maps `sum_range` by offsets from its top-left and ignores offsets outside its rectangle.
  - **VLOOKUP:** exact-match only; `range_lookup` must be provided and FALSE (omitted or TRUE -> `#VALUE!`, i.e. approximate match unsupported). Column index < 1 -> `#VALUE!`, beyond width -> `#REF!`, no match -> `#N/A`. Exact text lookup is case-insensitive with wildcard support; a blank matching cell is returned as `Value.Empty` (not coerced to 0) — flag for review if P2A expects 0.
  - **`#REF!` literals (P1A follow-up):** the frozen AST has no error-literal node, so an already-translated formula containing `#REF!` still needs a parser/contract decision; `src/eval/` can only return `#REF!` from lookup/out-of-range conditions.


## [Pre-Phase-2 Contract Update & Bugfixes] - AST Error Literal, `.hemo 1` Format Clauses, Lexer/Codec/Eval Fixes
- **Date / Agent:** 2026-12-22 / DeepSeek V4.1 Flash 1214
- **Files Created / Modified:**
  - `docs/CONTRACTS.md` (§1 `Expr.Error(ErrorCode)`; §2 `format` grammar documents `number`/`number:<u8>` with bare `number` = `number:0`, and duplicate declarations are last-wins while distinct declarations remain order-independent)
  - `src/model/ast.blood` (added `Error(ErrorCode)` variant to `Expr`)
  - `src/formula/formula.blood` (error-literal tokenization/parsing for all seven codes; `#REF!` range endpoints on either side of `:` collapse to `Expr.Error(Ref)`; `Expr.Error` handled in `extract_refs`; digit-containing identifiers followed by `(` lex as `Ident` so unknown functions evaluate to `#NAME?`)
  - `src/eval/eval.blood` (`Expr.Error(e)` evaluates to `Value.Error(e)`)
  - `src/eval/functions.blood` (`fn_sum` and `fn_sumif` return `#NUM!` when accumulated sum is non-finite)
  - `src/codec/codec.blood` (`parse_number_literal` rejects non-finite floats; insertion sorts replaced with `Vec.sort_by`)
  - `tests/formula_test.blood` (2 new test blocks)
  - `tests/eval_test.blood` (2 new test blocks)
  - `tests/codec_test.blood` (1 new test block)
  - `tests/conformance/functions_test.blood` (1 new test block)
  - `HANDOFF_LOG.md`
- **Tests Run:**
  - `blood check` -> `ok: check`
  - `blood lint` -> `ok: 0 lint findings`
  - `blood test` -> `ok listed=0 picked=93 executed=70 passed=93 failed=0 skipped=0 refused=0 cached=23`
  - `blood build` -> `ok: built cli.main -> cli`
  - All commands exit 0. Six test blocks added (93 total).
- **Assumptions / Contract Questions:**
  - Error literals are parsed case-insensitively; unknown `#...` tokens fail with `E_FORMULA_SYNTAX`. Any error literal parses standalone as `Expr.Error(code)`; only `#REF!` is accepted as a range endpoint and either `#REF!:ref` or `ref:#REF!` (including `#REF!:#REF!`) parses as `Expr.Error(ErrorCode.Ref)`. Non-`#REF!` error range endpoints are syntax errors.
  - `translate_formula` outputs such as `=#REF!` and `=SUM(#REF!:A2)` now re-parse and evaluate to `#REF!`; `translate_formula` still preserves existing error tokens untouched when re-translating.
  - Digit-containing identifiers are recognized as function identifiers only when they contain no `$`/`.` and the next non-whitespace byte is `(`; otherwise cell-reference parsing is unchanged (`=A1+1`, `=SUM(A1:B2)` still work).
  - `parse_number_literal` now rejects all non-finite `f64` values, which also causes CSV import to keep `NaN`/`Infinity`/`inf` fields as `Text`.
  - No contract questions blocking Phase 2 remain from this task; docs/CONTRACTS.md was updated in place per explicit user authorization.