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

## [P2B] - Effect Boundary, Atomic File I/O & In-Memory Mocks
- **Date / Agent:** 2026-12-22 / DeepSeek V4.1 Flash 1214
- **Task ID & Module:** P2B - `src/effects/`
- **Files Created / Modified:**
  - `src/effects/types.blood` (`FileRevision`, `LoadedText`, diagnostic code constants, `content_revision`, `effect_diagnostic`, `revision_conflict`)
  - `src/effects/fs.blood` (`FileSystem` service, `RealFileSystem` layer, `load_text`/`read_text`/`stat_revision`/`exists`/`write_atomic`/`write_force`/`write_if_unchanged`/`has_external_change`)
  - `src/effects/clock.blood` (`Clock` service, `RealClock` layer, `epoch_ms`/`monotonic_ms`)
  - `src/effects/stdio.blood` (`Stdio` service, `RealStdio` layer, stdout/stderr/stdin/exit-code helpers)
  - `src/effects/mock.blood` (`MockFs` + `MockFsControl`, `MockClock` + `MockClockControl`, `MockStdio` + `MockStdioControl` and control helpers)
  - `tests/effects_test.blood` (12 tests)
  - `HANDOFF_LOG.md`
- **Tests Run:**
  - Scoped: `blood check src/effects tests/effects_test.blood` -> `ok: check`
  - Scoped: `blood lint src/effects tests/effects_test.blood` -> `ok: 0 lint findings`
  - Scoped: `blood test tests/effects_test.blood` -> `listed=0 picked=12 executed=11 passed=12 failed=0 skipped=0 refused=0 cached=1` (12/12 passed)
  - Package-wide at handoff: `blood check` -> `ok: check`; `blood lint` -> rc 0 (only two existing advice findings in `tests/engine_test.blood`, none in `src/effects/` or `tests/effects_test.blood`); `blood test` -> `listed=0 picked=120 executed=11 passed=120 failed=0 skipped=0 refused=0 cached=109`; `blood build` -> `ok: built cli.main -> cli`.
  - Real-FS smoke tests passed under WSL Ubuntu using `std.test.TempDir` with deferred cleanup (atomic write, revision match, external-change conflict, forced overwrite, no temp leftovers).
- **Public API for P3B CLI / UI:**
  - Services default to real layers: `effects.FileSystem = effects.RealFileSystem`, `effects.Clock = effects.RealClock`, `effects.Stdio = effects.RealStdio`. A root `main` using them must declare `needs { effects.FileSystem, effects.Clock, effects.Stdio }`; tests should explicitly `provide { effects.MockFs, effects.MockClock, effects.MockStdio }`. Real-FS tests used `provide { std.sys.Host, effects.RealFileSystem }`.
  - `FileRevision { content_hash: u64, size: u64, mtime_ns: i64 }`, `matches(a,b) -> bool` compares all three; `LoadedText { content: str, revision: FileRevision }`.
  - Free functions (all `needs { FileSystem }` except pure types): `load_text(path) -> Result<LoadedText, Diagnostic>`, `read_text(path)`, `stat_revision(path)`, `exists(path)`, `write_atomic(path, content) -> Result<FileRevision, Diagnostic>`, `write_force(path, content) -> Result<FileRevision, Diagnostic>`, `write_if_unchanged(path, content, expected_rev) -> Result<FileRevision, Diagnostic>`, `has_external_change(path, expected_rev) -> Result<bool, Diagnostic>`.
  - `FileSystem` service ops: `read_text`, `write_atomic`, `stat_revision`, `exists` (all return `Result<..., model.Diagnostic>`).
  - Conflict diagnostic: code `E_REVISION_CONFLICT` (map to CLI exit 3), `file: .Some(path)`; other codes `E_FILE_NOT_FOUND`, `E_IO`, `E_UTF8`. Missing/removed file on `write_if_unchanged` is reported as `E_REVISION_CONFLICT`; `has_external_change` returns `Ok(true)` when missing. CLI exit-code mapping suggestion: any diagnostics from these effects map to exit 3.
  - Atomic real write: exclusive sibling temp via `std.sys.Fs.open(..., CreateNew)` using `temp_seed`, `write_all`, `sync(Stable)`, `close_quiet` before rename, `rename(tmp, path)`, cleanup on failure; returns `stat_revision` of the target.
  - `Clock` ops `epoch_ms() -> u64`, `monotonic_ms() -> u64`; helpers `effects.epoch_ms()`, `effects.monotonic_ms()`. `Stdio` ops `write_stdout(text)`, `write_stderr(text)`, `read_stdin()`, `report_exit_code(code) -> u8` (helpers same names); `read_stdin` drains input.
  - `MockFsControl` helpers via top-level functions: `MockFs.seed(path, content)`, `MockFs.external_write(path, content)`, `MockFs.external_remove(path)`, `MockFs.fail_reads(on)`, `MockFs.fail_writes(on)`, `MockFs.fail_after_temp(on)`, `MockFs.fail_rename(on)`, `MockFs.reset()`, `MockFs.file_count()`, `MockFs.has_file(path)`, `MockFs.temp_count()`, `MockFs.atomic_write_count()`. `MockClock` helpers: `set(epoch_ms, monotonic_ms)`, `advance(delta_ms)`, `read_epoch_ms()`, `read_monotonic_ms()`, `reset()`. `MockStdio` helpers: `feed_stdin(text)`, `reset()`, `clear_stdout()`, `clear_stderr()`, `stdout_text()`, `stderr_text()`, `stdin_left()`, `exit_code() -> Option<u8>`.
- **Assumptions / Contract Questions:**
  - `FileRevision.matches` compares content hash + size + mtime (touch/metadata change also counts as an external change; safe/strict).
  - `write_if_unchanged` uses a check-then-atomic-write sequence (no OS file lock cross-process race guarantee beyond the revision check); sufficient for single-process CLI transactions and requested behavior.
  - Transient test/cache contention was observed while concurrent P2A worker edited `tests/engine_test.blood`; retried and final repo-wide check/lint/test/build passed.
  - No contract guide edits were needed; TODO(P3B): map effect diagnostics (`E_REVISION_CONFLICT`, `E_IO`, `E_FILE_NOT_FOUND`, `E_UTF8`) to CLI exit status 3 as documented in `docs/CONTRACTS.md` Section 4.

## [P2A] - Core Calculation Engine, Transactions & Undo/Redo
- **Date / Agent:** 2026-12-22 / DeepSeek V4.1 Flash 1214
- **Task ID & Module:** P2A - `src/engine/`
- **Files Created / Modified:**
  - `src/engine/engine.blood` (pure engine state, transactions over all four `PrimitiveMutation` kinds, undo/redo stacks, incremental/full recalculation, `format_value`, copy/paste with reference translation, `inspect`/`explain`)
  - `tests/engine_test.blood` (16 tests)
  - `HANDOFF_LOG.md`
- **Tests Run:**
  - Scoped: `blood check src/engine/engine.blood tests/engine_test.blood` -> `ok: check`
  - Scoped: `blood lint src/engine/engine.blood tests/engine_test.blood` -> `ok: 0 lint findings`
  - Scoped: `blood test tests/engine_test.blood` -> 16 passed, 0 failed, 0 skipped
  - Package-wide at handoff: `blood check` -> `ok: check`; `blood lint` -> `ok: 0 lint findings`; `blood test` -> `ok picked=121 passed=121 failed=0 skipped=0 refused=0`; `blood build` -> `ok: built cli.main -> cli`
- **Public API for P3A/P3B (`namespace engine`):**
  - Constants: `MAX_EXPLAIN_STEPS = 256`, `MAX_EXPLAIN_DEPTH = 32`, `CURRENCY_DECIMALS = 2`, `PERCENT_DECIMALS = 2`.
  - Data: `Engine { workbook, values: Map<CellAddr, Value>, asts: Map<CellAddr, Expr>, graph: deps.DepGraph, undo_stack: Vec<UndoEntry>, redo_stack: Vec<UndoEntry> }`, `UndoEntry { before, after }`, `TransactionResult { committed: bool, mutations_applied: u64, diagnostics: Vec<Diagnostic> }`, `FormatOp = General | Number(u8) | Currency | Percent | Bold | Align(Alignment) | Fill(str)`, `InspectResult`, `ExplainResult`, `ExplainStep`, `Clipboard`, `ClipCell`.
  - Construction/recalc: `Engine.new(move wb) -> Engine`, `Engine.empty() -> Engine`, `Engine.from_workbook(move wb) -> (Engine, Vec<Diagnostic>)`, `Engine.recalc_all(mut e) -> Vec<Diagnostic>` (also free `recalc_all`).
  - Atomic edits (one undo entry each; invalid formulas reject with no mutation): `Engine.commit(mut e, move mutations: Vec<PrimitiveMutation>) -> TransactionResult`, `set_input(mut e, addr, input)`, `clear_range(mut e, range)`, `set_range_style(mut e, range, style)`, `set_cell_style(mut e, addr, style)`, `apply_format(mut e, range, FormatOp)`, `set_col_width(mut e, col, Option<u16>)`, `set_row_height(mut e, row, Option<u16>)`; free aliases for all except `set_cell_style`/`apply_format`/`set_range_style` etc. are provided too (see bottom of `src/engine/engine.blood`).
  - Undo/redo: `Engine.undo(mut e) -> bool`, `Engine.redo(mut e) -> bool`, `Engine.can_undo(e)`, `Engine.can_redo(e)` (free aliases).
  - Copy/paste: `Engine.copy_range(e, range) -> Clipboard`, `Engine.paste_clipboard(mut e, clip, target)` and `Engine.paste(mut e, clip, target)`, `paste` free alias. Top-left target anchoring, `formula.translate_formula` deltas, `$` fixed, out-of-bounds -> `#REF!`, rectangular paste clears blank source offsets.
  - Display/query: `format_value(value, style) -> str`; `Engine.inspect(e, addr) -> InspectResult`; `Engine.explain(e, addr) -> ExplainResult`; helpers `cell_input`, `cell_value`, `cell_display`, `resolved_style`, `raw_style_id`.
- **Assumptions / Contract Questions:**
  - Recalculation assigns `#CIRC!` to every circular cell before evaluating `eval_order`, so downstream dependents read `#CIRC!`. `recalc_all`/incremental return `E_CIRCULAR_REF` diagnostics per circular cell (`cell` set). Loaded formulas that fail parsing produce their parser diagnostic (with `cell` set) and evaluate to `#VALUE!`.
  - `Workbook.style_table` is never re-sorted or rebuilt: edits only call `intern_style` (append/dedupe). `SetCellStyle { style: 0 }` removes the entry from `sheet.styles`, keeping sparse sheets; undo restores the prior `StyleId`.
  - `format_value` canonical display choices: General = `push_f64_shortest_compact` (integral `0` for zero), Number(d) = fixed d decimals (clamped at 18 for f64 then zero-padded for d > 18), Currency = `-$12.50` / `$12.50` with 2 decimals (no thousands separators), Percent = value*100 with 2 decimals + `%`. Non-numeric values ignore number format (`TRUE`/`FALSE`, error codes, text, empty).
  - Paste copies cell inputs (values/text/formulas) only; destination cell styles are not copied. Pasting outside grid bounds rejects atomically with diagnostic `E_PASTE_BOUNDS` at target.
  - `explain` error origin traces first upstream precedent with the same error code (bounded depth); circular origins may resolve to a member of the cycle. Trace depth capped at 32, steps at 256, with `truncated: true`.
  - No contract guide edits needed; no host effects in `src/engine/`.


## [P2-Review] - Phase 2 Review Fixes (`src/effects/`, `src/engine/`)
- **Date / Agent:** 2026-12-23 / Review Agent
- **Files Created / Modified:**
  - `src/effects/clock.blood` (fixed `RealClock.epoch_ms` and `RealClock.monotonic_ms` divisor from `1000` to `1000000` for nanoseconds -> milliseconds)
  - `src/effects/fs.blood` (promoted `load_text` to a `FileSystem` service op so `RealFileSystem` reads+stats once; `real_write_atomic` stats without re-reading)
  - `src/effects/mock.blood` (implemented `FileSystem.load_text` on `MockFs` under a single mutex lock)
  - `src/engine/engine.blood` (aligned `capture_before` for `SetCellInput` and `SetCellStyle` to use `sheet_index(e, sheet)`)
  - `tests/effects_test.blood` (added `RealClock` millisecond-range smoke test)
  - `HANDOFF_LOG.md`
- **Tests Run:**
  - `blood check` -> `ok: check`
  - `blood lint` -> `ok: 0 lint findings`
  - `blood test` -> `122 passed, 0 failed, 0 skipped`
  - `blood build` -> `ok: built cli.main -> cli`
- **Assumptions / Contract Questions:** None. Phase 2 is ready to commit and kick off Phase 3 (P3A + P3B).
