# Hemogrid Agent-First Evaluation & Readiness Framework

This guide defines how we will evaluate Hemogrid's core thesis—that an agent-first, plain-text, keyboard-native spreadsheet is measurably superior to traditional binary/XML spreadsheets (such as Microsoft Excel) for AI-assisted financial modeling—and lays out the staged roadmap to get the codebase ready before running formal benchmarks.

---

## 1. The Core Thesis: What Proves Hemogrid Wins

Hemogrid does not need to replicate 40 years of legacy spreadsheet features to prove its value. It wins if we can demonstrate, with reproducible benchmarks, that for **financial analyst workflows driven by LLMs/agents and reviewed by humans**, Hemogrid beats traditional spreadsheet toolchains across four dimensions:

1. **Agent Effectiveness & Ease of Use:** Higher first-pass task accuracy (`Pass@1`), fewer agent turns, and fewer tokens to build, audit, and modify multi-sheet financial models compared to `.xlsx` + Python (`openpyxl`/`xlsxwriter`) or desktop COM automation.
2. **Reliability & Zero Silent Corruption:** Zero file-recovery prompts, zero stale cached values, zero crashes on malformed edits, and deterministic atomic saves with revision conflict protection.
3. **System Efficiency at Scale:** Lower RAM, CPU, and GPU overhead, faster cold-open and incremental recalculation latency, and predictable memory growth as workbooks scale in rows and formula complexity.
4. **Transparency & Context Efficiency:** Smaller, human- and LLM-readable diffs, direct plain-text inspection, and bounded JSON queries (`check`, `read`, `inspect`, `explain`) that eliminate pixel-scraping and XML/ZIP parsing overhead.

---

## 2. Current Codebase Readiness Audit

Hemogrid's foundation is unusually strong for this stage: 272 passing Blood tests, 7 keyboard-only WinApp E2E suites, property-based incremental-vs-full recalculation parity tests, undo/redo round-trip tests, multi-sheet cross-sheet formulas, a top formula bar with Point mode, and a structured JSON `hemo` CLI.

However, auditing the current implementation reveals **six concrete gaps and scaling bottlenecks** that will skew benchmarks if we run formal evaluations before addressing them:

### A. Engine & Dependency Scaling Bottlenecks (Will hurt CPU/RAM/Latency benchmarks)
1. **Per-formula full-sheet key scanning (`src/engine/engine.blood`):**
   - `eval_formula()` currently re-runs `formula.extract_all_refs(ast)`, scans *every* key in `sheet.inputs` and `e.values` for each range reference, copies those values into a fresh `Map<CellKey, Value>`, and clones `sheet_names` on every formula evaluation.
   - Complexity: $O(F \times N)$ for $F$ range formulas over $N$ populated cells. At 10k rows and 1k formulas, that is ~10M key scans per recalc.
2. **Linear range-subscription vector (`src/deps/deps.blood`):**
   - `DepGraph.range_subs` is a flat `Vec<RangeSub>`. Every `set_sheet_dependencies()` filters the full vector ($O(R^2)$ during `recalc_all`), and every step of `recalc_plan()` / `dependents()` scans all range subscriptions ($O(V \times R)$).
3. **Dense range iteration in evaluator (`src/eval/functions.blood`):**
   - Range functions (`SUM`, `SUMIF`, `VLOOKUP`, etc.) iterate every `(row, col)` coordinate in a range rectangle. A sparse `=SUM(A1:A100000)` performs 100,000 map lookups instead of iterating only populated cells in the range.
4. **Per-cell format expansion on canonical save (`src/codec/codec.blood`):**
   - Canonical save emits one `format <A1> <prop>` line per cell rather than coalescing contiguous ranges. Formatting `B2:B50000 currency` writes 50,000 `format` lines—inflating `.hemo` file size, parse time, and LLM token count.

### B. Agent-First & Financial Modeling Gaps (Will hurt Agent/LLM benchmarks)
5. **Cross-sheet `inspect` / `explain` gap (`src/engine/engine.blood`):**
   - `InspectResult` and `ExplainStep` currently store `CellAddr` (active-sheet only) rather than `CellKey` (sheet + address). In multi-sheet financial models (e.g., `Assumptions -> Revenue -> Income Statement -> Cash Flow`), agents cannot trace precedents or error origins across sheets.
6. **CLI batching & capability discovery (`src/cli/main.blood`):**
   - `hemo mutate` only accepts `--cmd` CLI flags, which hits Windows command-line length limits (~8k–32k chars) when an agent constructs a multi-hundred-cell model in one transaction. There is no `--stdin` / batch file mode, nor a `hemo capabilities` command to advertise supported functions/commands/limits to an agent.
7. **Financial modeling function & structural coverage (`src/eval/functions.blood`, `src/engine/engine.blood`):**
   - The 26 MVP functions cover basic budgets, but real financial analyst models require:
     - Lookups: `INDEX`, `MATCH`, `XLOOKUP`
     - Multi-criteria & matrix math: `SUMIFS`, `COUNTIFS`, `AVERAGEIFS`, `SUMPRODUCT`, `ROUNDUP`, `ROUNDDOWN`
     - Financial math: `NPV`, `IRR`, `XIRR`, `PMT`, `PV`, `FV`
     - Date serial functions: `DATE`, `YEAR`, `MONTH`, `DAY`, `EDATE`, `EOMONTH`
     - Structural edits: insert/delete rows and columns with formula reference rewriting.

---

## 3. Staged Roadmap & Evaluation Gates

Do not wait until the product is "done" to measure, and do not run public/definitive head-to-head comparisons before the product can express real financial models. Use four stages with explicit gates:

```mermaid
flowchart LR
    S0["Stage 0: Baseline Harness\n(Start Now)"] --> S1["Stage 1: Financial Parity\n(Functions + Cross-Sheet Trace)"]
    S1 --> S2["Stage 2: Agent Ergonomics\n(Batch CLI + Compact Output)"]
    S2 --> G1(("Gate 1:\nStart Agent/LLM Evals"))
    G1 --> S3["Stage 3: Scale & Perf\n(Indexed Deps + Sparse Eval)"]
    S3 --> G2(("Gate 2:\nStart Scale Benchmarks"))
    G2 --> S4["Stage 4: Analytics & Connectors\n(DuckDB + External Data)"]
```

### Stage 0: Baseline Instrumentation (Start Now)
- **Goal:** Establish repeatable local measurements *before* optimizing, so every future change has a verified before/after delta.
- **Deliverables:**
  - Create a `benchmarks/` harness with deterministic workbook generators at four tiers: **Small** (1k cells), **Medium** (10k cells / 2k formulas), **Large** (100k cells / 20k formulas), and **Wide-Sparse** (extreme coordinates up to `XFD100000`).
  - Record baseline wall time, CPU time, peak RAM (working set), and `.hemo` file size (raw & gzipped) on `hemo check`, `hemo read`, and `hemo mutate`.
  - Keep all benchmark scripts outside `src/` so the core engine remains pure.

### Stage 1: Minimum Viable Financial Modeling
- **Goal:** Hemogrid can faithfully build a 3-statement financial model, a 5-year DCF, and a SaaS/variance model without formula workarounds.
- **Deliverables:**
  - Add core analyst functions: `INDEX`, `MATCH`, `SUMIFS`, `COUNTIFS`, `AVERAGEIFS`, `SUMPRODUCT`, `ROUNDUP`, `ROUNDDOWN`, `NPV`, `IRR`, `PMT`, and date serial functions (`DATE`, `YEAR`, `MONTH`, `DAY`, `EOMONTH`, `EDATE`).
  - Upgrade `InspectResult` and `ExplainStep` to `CellKey` (sheet-qualified) so `hemo inspect` and `hemo explain` trace precedents, dependents, and error origins across sheets.
  - Implement row/column insert & delete with automatic formula reference rewriting (preserving undo/redo and engine parity).

### Stage 2: Agent-First Ergonomics
- **Goal:** Minimize turns, tokens, and failure modes when an LLM operates Hemogrid.
- **Deliverables:**
  - Add `hemo mutate <file> --stdin` (or `--script <path>`) for atomic multi-hundred-command transactions without OS argv limits.
  - Add `hemo capabilities` returning a machine-readable JSON manifest of supported functions (with arity), commands, format tokens, and engine limits—preventing LLMs from hallucinating unsupported Excel functions.
  - Coalesce contiguous range formatting in canonical `.hemo 1` output (e.g., `format B2:B100 currency` instead of 99 lines) while preserving deterministic canonical ordering.
  - Add a token-efficient read mode (e.g., `hemo read --compact` or `--values-only`) so agents inspecting 500 cells don't burn context on repeated default style objects.
  - Author a concise **Hemogrid Agent Guide / Skill** (<= 1,500 tokens) documenting `.hemo 1` syntax and `hemo` CLI patterns.
- **-> GATE 1 (Start Agent/LLM Evaluations):** Once Stages 1 & 2 are complete, launch the **Pillar 1 (FinModel-Bench)** head-to-head LLM evaluation suite.

### Stage 3: Engine & Storage Performance Scaling
- **Goal:** Eliminate quadratic/superlinear bottlenecks so Hemogrid decisively outperforms Excel and Python spreadsheet libraries on CPU, RAM, and latency up to 100k–500k+ cells.
- **Deliverables:**
  - Replace `eval_formula()`'s per-call map scanning/cloning with direct read-only lookup into `Engine.values` and `workbook.sheets`.
  - Index `DepGraph.range_subs` (by sheet + column/row buckets or an interval/R-tree structure) so `recalc_all` and `recalc_plan` avoid $O(R^2)$ and $O(V \times R)$ scans.
  - Add sparse range iteration (e.g., sorted per-column or per-row populated-cell index) so `SUM(A1:A100000)` visits only populated cells rather than 100,000 empty coordinates.
  - Profile native UI frame times and GPU memory under large viewports and rapid scrolling (`hemo ui`).
- **-> GATE 2 (Start Formal Scale & System Benchmarks):** Once Stage 3 is complete, run full head-to-head **Pillar 3 (CPU/RAM/GPU/Latency)** and **Pillar 4 (File Size)** benchmarks against Excel, LibreOffice Calc, and `openpyxl`.

### Stage 4: Embedded Analytics & Data Connectors (Long-Term Architecture)
- **Where DuckDB & data connectors fit without breaking Hemogrid's principles:**
  - Hemogrid's Product Guide states: *".hemo files are plain-text, diffable, and not a general SQL database."*
  - Putting 500,000 raw transaction rows into a plain-text `.hemo` file (or an `.xlsx` file) is the wrong abstraction for both humans and LLMs.
  - Instead, separate **Logic** from **Raw Data**:
    - **`.hemo` workbook (Logic Layer):** Assumptions, formulas, formatting, layout, and declarative **data source / query bindings** (small, Git-diffable, LLM-readable).
    - **Embedded DuckDB + Connectors (Data Layer, behind `src/effects/`):** Queries external CSV, Parquet, SQL databases, or APIs in-process and materializes bounded result tables or aggregated outputs into designated sheet ranges.
  - **Why this is a killer agent advantage:** An agent can inspect a 200-line `.hemo` model + a 10-line SQL query instead of choking on a 150 MB `.xlsx` file with hidden PowerQuery XML blobs.

---

## 4. The Four-Pillar Evaluation Framework

When Gates 1 and 2 are reached, evaluate Hemogrid against control baselines using these four pillars.

### Control Baselines
1. **Excel + Python (`openpyxl` / `xlsxwriter` + LibreOffice/Excel COM recalc):** The dominant workflow LLMs currently use to generate financial spreadsheets.
2. **Excel Desktop (COM / Win32 or Office Scripts):** Native Excel automation baseline for runtime performance and crash/recovery comparison.
3. **LibreOffice Calc (Headless):** Open-source headless calculation baseline for CLI/batch performance.

---

### Pillar 1: Agent/LLM Ease of Use ("FinModel-Bench")

Run the same set of LLMs (at least one frontier reasoning model and one fast/cost-optimized model, across 3–5 runs per task) on identical prompts under two harnesses: **Hemogrid (`hemo` CLI + `.hemo`)** vs. **Excel (`openpyxl` + LibreOffice/Excel recalc)**.

| Task Tier | Financial Analyst Scenario | Verification Criteria |
|---|---|---|
| **T1: Budget & Variance** | Build a 12-month operating budget with Actual vs. Budget variance (`$` and `%`), totals, and currency/percent formatting. | Exact numeric match on all outputs; formulas (not hardcoded values) in all derived cells; valid formatting. |
| **T2: 3-Statement Model** | Build a 3-year linked model (`Assumptions`, `IncomeStatement`, `BalanceSheet`, `CashFlow`) with cross-sheet formulas. | Balance sheet balances (`Assets - Liabilities - Equity == 0`) in all years; changing revenue growth in `Assumptions` propagates accurately across all 3 statements. |
| **T3: DCF & Sensitivity** | Build a 5-year unlevered FCF DCF with WACC, terminal value, and a 2D sensitivity grid. | Exact NPV/enterprise value match; sensitivity grid dynamically recalculates when WACC/growth inputs change. |
| **T4: Audit & Debug** | Given a broken 200-formula multi-sheet model containing a hidden circular reference, a `#REF!` error, and a sign flip, identify root causes and fix them. | Agent correctly identifies root-cause cells, fixes all 3 defects without breaking other formulas, and passes full check. |
| **T5: Analyst Revision** | Modify an existing model: insert a new product line row, add a Q5 column, update tax rate, and explain the drivers of the EBITDA delta. | Reference integrity preserved after structural edit; explanation cites exact precedent cells and values. |

**Primary Metrics:**
- **Pass@1 Rate (%):** Task passes all automated numeric + formula-integrity assertions on the first submission.
- **Total Agent Turns:** Number of LLM tool-call round trips to reach a verified workbook.
- **Total Token Cost:** Sum of input + output tokens (including file reads, tool outputs, and error-fix retries).
- **Wall-Clock Time (s):** End-to-end completion time.
- **Silent Failure Rate (%):** Cases where the agent *claims* success, but the workbook contains hardcoded numbers where formulas were required, stale cached values, or formula errors.

---

### Pillar 2: Reliability, Crash & Corruption Resistance

Directly tests the pain points of Excel automation (corrupted `.xlsx` zips, "Excel found unreadable content" repair dialogs, stale formula caches, locked files, and COM hangs).

| Test Scenario | What Is Measured | Target for Hemogrid |
|---|---|---|
| **Concurrent Write / External Edit** | External process modifies file while open or between CLI calls. | 0 silent overwrites (`E_REVISION_CONFLICT` exit 3); file remains 100% valid. |
| **Malformed Formula / File Injection** | Agent writes invalid syntax, unknown function, or broken quote. | 0 crashes; previous valid state preserved; structured diagnostic with exact line/cell/span. |
| **Circular Reference Injection** | Introduce 2-cell and 2,000-cell dependency cycles. | Deterministic `#CIRC!` + `E_CIRCULAR_REF`; 0 stack overflows or hangs; clean recovery when cycle is broken. |
| **Crash-Mid-Save Simulation** | Interrupt write during save. | Atomic temp-file-and-rename leaves prior valid workbook intact; 0 partial/corrupt files. |
| **Cached-Value Staleness** | Edit an input cell externally and immediately read a dependent formula. | 0 stale reads (values are always derived deterministically from inputs). |

---

### Pillar 3: System Performance (CPU, RAM, GPU, Latency)

Measured on fixed, documented Windows hardware with cold and warm runs (median + p95 across 10 iterations).

**Workload Matrix:**
- **W1 (Small Model):** 1,000 cells, 300 formulas, 3 sheets (typical monthly model).
- **W2 (Medium Model):** 25,000 cells, 5,000 formulas, 5 sheets (complex multi-tab corporate model).
- **W3 (Large Dataset + Rollups):** 100,000 raw data rows + 1,000 `SUMIF`/`SUMIFS`/`VLOOKUP` rollups.
- **W4 (Deep Dependency Graph):** 10,000-step chain + dense cross-sheet DAG.

**Metrics:**
- **Cold Load + Full Recalc (ms):** Process start -> file parsed -> all formulas evaluated -> ready.
- **Incremental Edit Latency (ms):** Single input change -> dependent subgraph recalculated (p50, p95, p99).
- **Batch Mutation Throughput (cells/sec):** Applying 1,000 and 10,000 cell/formula mutations atomically.
- **Peak Memory / Working Set (MB):** Measured via Windows `PeakWorkingSet64` for both headless CLI (`hemo`) and native GUI (`hemo ui`).
- **CPU Time (ms):** User + Kernel CPU time per operation.
- **GPU / Render Cost (GUI):** Frame time (ms/frame) and GPU memory (MB) during continuous scrolling, Visual selection, and Formula Point Mode on W1–W3.

---

### Pillar 4: File Size, Diffability & Context Footprint

| Metric | How to Measure | Why It Matters |
|---|---|---|
| **On-Disk Size (Raw & Gzipped)** | Compare `.hemo` vs. `.xlsx` (which is already ZIP-compressed) across W1–W3. | Exposes where plain text wins (small/medium models, zero XML boilerplate) and where range-coalescing or external DuckDB tables are needed (W3). |
| **LLM Token Footprint** | Tokenize `.hemo` vs. unzipped `.xlsx` XML (`sheet1.xml` + `sharedStrings.xml` + `styles.xml`) vs. `hemo read` JSON. | Directly predicts LLM context window consumption and API cost. |
| **Git Diff Cleanliness** | Change 1 formula and 1 format; count diff lines and human readability. | Proves version-control & code-review superiority for financial governance/SOX auditability. |

---

## 5. Recommended Immediate Next Steps

To move smoothly from where Hemogrid is today into Gate 1 and Gate 2:

1. **Build Stage 0 Baseline Script (`benchmarks/run_perf.ps1`):** Generate W1–W3 `.hemo` workbooks and record today's baseline load/recalc time, peak RAM, and file size.
2. **Close the Cross-Sheet Trace Gap:** Upgrade `InspectResult` / `ExplainStep` to `CellKey` so `hemo inspect` and `hemo explain` trace across sheets.
3. **Add Financial Analyst Function Pack:** Implement `INDEX`, `MATCH`, `SUMIFS`, `COUNTIFS`, `AVERAGEIFS`, `SUMPRODUCT`, `NPV`, `IRR`, `PMT`, and date serial functions with conformance tests.
4. **Add Agent Batching & Discovery:** Implement `hemo mutate --stdin`, `hemo capabilities`, and range-coalesced `format` output in `.hemo 1`.
5. **Run Pilot FinModel-Bench (Gate 1):** Execute T1–T4 with 2 models comparing Hemogrid vs. `openpyxl`+Excel to validate the thesis and let real agent failure logs guide Stage 3 optimizations.
