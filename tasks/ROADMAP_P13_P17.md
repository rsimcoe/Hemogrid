# Hemogrid Roadmap: Phases P13 – P17 (Performance, Agent-First Ergonomics & Evaluation)

This master roadmap organizes the gaps and bottlenecks identified in `docs/EVALUATION_FRAMEWORK.md` into five sequential phases (`P13`–`P17`). Each phase breaks into lane-scoped tasks ready for DeepSeek subagents, with built-in automated evaluations and a human/architect review gate between phases.

---

## Phase 13: Engine Performance Overhaul & Baseline Harness (Current Phase)
**Goal:** Establish a reproducible performance baseline (including `--release --opt 3 --lto thin` builds), then eliminate all quadratic/superlinear bottlenecks in `src/engine/`, `src/deps/`, and `src/eval/` so Hemogrid recalculates 10k–100k+ cell workbooks with low latency and low RAM.

- **`P13A` — Baseline Benchmark Harness & Release Build Pipeline** (`tasks/P13A_perf_baseline_harness.md`)
  - Add `-Release` (`--release --opt 3 --lto thin`) to `scripts/build-windows.ps1`.
  - Build `benchmarks/run_perf.ps1` generating deterministic synthetic workbooks (W1: 1k cells, W2: 25k cells / 5k formulas, W3: 100k rows + 1k range rollups, W4: 5k-step deep chain) and recording wall time, CPU time, peak RAM (`PeakWorkingSet64`), and `.hemo` file size (raw & gzipped) into `benchmarks/results/baseline.json`.
  - *Eval:* Repeatable JSON baseline captured before engine changes; zero changes to `src/`.
- **`P13B` — Zero-Copy Formula Evaluation & Pre-Indexed Sheet Lookup** (`tasks/P13B_zero_copy_eval.md`)
  - Eliminate `eval_formula()`'s per-formula `extract_all_refs`, full-sheet `inputs`/`values` scanning, fresh `Map` copying, and `sheet_names` cloning.
  - Eliminate `e.asts.get_cloned(key)` heap cloning during recalc; use read-only view/borrow into `Engine.values` and a pre-indexed `Map<str, SheetId>` for cross-sheet resolution.
  - *Eval:* All 272+ tests & property parity tests pass; benchmark delta shows dramatic drop in W2/W3 recalc time and peak RAM.
- **`P13C` — Spatially Indexed Range Subscriptions & Bulk-Load DepGraph** (`tasks/P13C_indexed_deps_levelized.md`)
  - Replace flat `Vec<RangeSub>` in `src/deps/deps.blood` with owner-indexed removal ($O(1)$ per cell edit) and spatial strip/column buckets (eliminate $O(R^2)$ `recalc_all` and $O(V \times R)$ `recalc_plan` / `dependents`).
  - Add bulk-load / batch dependency registration and levelized topological order output (`recalc_levels`) ready for future parallel evaluation.
  - *Eval:* Stress test with 5,000+ range subscriptions passes rapidly; deterministic incremental == full parity verified; benchmark delta recorded.
- **`P13D` — Sparse Columnar Value Index & Fast Range Aggregations** (`tasks/P13D_columnar_sparse_eval.md`)
  - Maintain a per-sheet sorted sparse column index in `src/engine/` and expose sparse range-entry lookup through `eval.ValueLookup` (preserving strict layer separation: `src/eval/` never imports `src/engine/`).
  - Update range-consuming functions (`SUM`, `AVERAGE`, `MIN`, `MAX`, `COUNT`, `COUNTA`, `SUMIF`, `COUNTIF`, `VLOOKUP`) to iterate only populated cells in the range (with tight numeric loops).
  - *Eval:* Full Phase 13 before/after performance report comparing `P13A` baseline vs. `P13D` across W1–W4 (wall time, CPU, peak RAM, incremental latency).

**Phase 13 Review Gate:** All unit, property, conformance, and stress tests pass (`blood.exe check`, `lint`, `test`); W2/W3 recalc time and peak RAM improve by an order of magnitude over `P13A` baseline; incremental == full recalc parity holds 100%.

---

## Phase 14: Compact Storage & Agent-First CLI Ergonomics
**Goal:** Shrink `.hemo` file size and LLM token footprint, enable cross-sheet error/value tracing, and remove CLI friction for agents building multi-hundred-cell workbooks.

- **`P14A` — Deterministic Range-Coalesced `format` Serialization (`src/codec/`)**
  - Coalesce contiguous same-property format cells into minimal deterministic `format <Range> <token>` lines on canonical save (`format B2:B50000 currency` -> 1 line instead of 50,000).
  - *Eval:* Round-trip property tests + W2/W3 file-size and token-count reduction benchmark.
- **`P14B` — Cross-Sheet `inspect` & `explain` (`src/model/`, `src/engine/`, `src/commands/`, `src/cli/`, `docs/CONTRACTS.md`)**
  - Upgrade `InspectResult` and `ExplainStep` to `CellKey` (sheet-qualified precedents, dependents, and error origins across sheets).
  - *Eval:* Multi-sheet error-origin trace tests (3-sheet chain with `#DIV/0!` / `#CIRC!` / `#REF!`) through both engine and `hemo inspect`/`explain` JSON.
- **`P14C` — Agent Batching, Discovery & Compact Reads (`src/cli/`, `src/commands/`)**
  - Add `hemo mutate <file> --stdin` and `--script <path>` for atomic multi-hundred-command transactions without Windows argv limits.
  - Add `hemo capabilities` (machine-readable JSON of supported functions, commands, format tokens, limits).
  - Add `hemo read --compact` (omits default styles and redundant fields to cut LLM context usage).
  - *Eval:* 500-command atomic batch test + JSON token-count comparison (`--compact` vs default).

**Phase 14 Review Gate:** W3 `.hemo` file size drops sharply; agents can build and cross-sheet-debug a 3-sheet workbook via `hemo mutate --stdin` + `hemo explain` cleanly.

---

## Phase 15: Financial Analyst Function Pack
**Goal:** Reach minimum viable financial modeling parity so agents and analysts can build 3-statement models, DCFs, and cohort/variance models with zero formula workarounds.

- **`P15A` — `^` (`Pow`) Operator & Multi-Criteria / Math Pack (`src/model/`, `src/formula/`, `src/eval/`, `docs/CONTRACTS.md`)**
  - Add `BinaryOp.Pow` (`^`, right-associative, higher precedence than `*`/`/`) plus `POWER`, `SUMIFS`, `COUNTIFS`, `AVERAGEIFS`, `SUMPRODUCT`, `ROUNDUP`, `ROUNDDOWN`.
  - *Eval:* Conformance test suite covering precedence (`-2^2`, `2^3^2`), error propagation, and multi-criteria matching.
- **`P15B` — Financial Math & Modern Lookups (`src/eval/`)**
  - Add `INDEX`, `MATCH`, `XLOOKUP`, `NPV`, `IRR`, `PMT`, `PV`, `FV` with documented coercion and convergence rules.
  - *Eval:* Financial conformance corpus verified against known analytical/reference values to 1e-9 precision.
- **`P15C` — Date Serial Functions & Reference Financial Model Evaluation (`src/eval/`, `tests/conformance/`)**
  - Add `DATE`, `YEAR`, `MONTH`, `DAY`, `EDATE`, `EOMONTH` (spreadsheet serial numbers, leap-year handling).
  - Build a golden 3-Statement + 5-Year DCF `.hemo` conformance test verifying end-to-end balance-sheet tie-out and sensitivity recalculation.

**Phase 15 Review Gate (Gate 1 — Ready for Pilot Agent/LLM Evals):** Full 3-Statement + DCF model runs cleanly with 0 workarounds.

---

## Phase 16: Structural Edits (Insert / Delete Rows & Columns)
**Goal:** Support real analyst model revisions (inserting a new line item or adding a forecast period) with automatic formula reference rewriting and full undo/redo.

- **`P16A` — Structural Mutation Contract, Reference Rewriting & Undo/Redo (`src/model/`, `src/formula/`, `src/engine/`, `docs/CONTRACTS.md`)**
  - Add `InsertRows`, `DeleteRows`, `InsertCols`, `DeleteCols` primitives; rewrite same-sheet and cross-sheet cell/range references (converting deleted targets to `#REF!`) and shift styles/widths/heights.
- **`P16B` — Semantic Commands, Headless CLI & UI Wiring (`src/commands/`, `src/cli/`, `src/ui/`)**
  - Expose `:row-insert`, `:row-delete`, `:col-insert`, `:col-delete` with help, completion, `hemo mutate` support, and UI menu integration.
- **`P16C` — Property & WinApp E2E Evaluation (`tests/property/`, `tests/winapp/`)**
  - Seeded property tests verifying `insert -> delete` and `undo -> redo` exact workbook/value restoration; WinApp E2E test.

---

## Phase 17: Formal Head-to-Head Evaluation Suite (FinModel-Bench & System Scale)
**Goal:** Run reproducible, apples-to-apples evaluations proving Hemogrid's advantage over legacy spreadsheet toolchains.

- **`P17A` — FinModel-Bench Automated Agent Harness (`benchmarks/finmodel_bench/`)**
  - Implement T1–T5 financial analyst tasks, automated graders (numeric accuracy + formula integrity + zero silent corruption), and metrics logging (`Pass@1`, turns, input/output tokens, wall time) comparing Hemogrid vs. `openpyxl` + LibreOffice/COM.
- **`P17B` — Head-to-Head System Performance & File-Size Report (`benchmarks/compare_excel.ps1`)**
  - Automated comparison of CPU, peak RAM, GPU frame time, cold/incremental recalc latency, raw & gzipped file size, and LLM token footprint across W1–W4.
