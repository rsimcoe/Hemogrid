# Task P17A: FinModel-Bench — Automated Agent/LLM Financial Modeling Evaluation Suite

## Objective
Build **FinModel-Bench** (`benchmarks/finmodel_bench/`), a reproducible, two-layer evaluation suite that measures **Agent/LLM Ease of Use** for Hemogrid (`.hemo` + `hemo` CLI) vs. `.xlsx` + Python (`openpyxl` + optional COM recalc) across all 5 financial analyst task tiers from `docs/EVALUATION_FRAMEWORK.md`:
- **T1:** 12-Month Operating Budget & Variance (`$` and `%`)
- **T2:** 3-Year Linked 3-Statement Model (`Assumptions`, `IncomeStatement`, `BalanceSheet`, `CashFlow`) with Balance Sheet tie-out (`0.0`)
- **T3:** 5-Year Unlevered FCF DCF + WACC/Growth Sensitivity Grid + `IRR`
- **T4:** Audit & Debug (broken 3-sheet workbook with a hidden circular reference, a `#DIV/0!` / `#REF!` error, and a sign flip)
- **T5:** Analyst Structural Revision (insert a new line-item row and a new forecast column on a 5-sheet model, update tax rate, preserve reference integrity, and explain the EBITDA delta)

**Two-Layer Design:**
1. **Layer 1 (Deterministic Core — zero API key required):** Standardized task prompt packs (for both `hemogrid` and `xlsx` harnesses), deterministic seed workbooks for T4 and T5 (both `.hemo` and `.xlsx`), golden reference solutions, and automated Python graders verifying **numeric accuracy**, **formula integrity** (rejecting hardcoded outputs!), **live sensitivity propagation**, and **zero silent corruption/errors**.
2. **Layer 2 (Pluggable LLM Driver — OpenAI-compatible HTTP API):** A clean Python tool-use runner (`run_agent_eval.py`) configured via env vars (`FINMODEL_API_BASE`, `FINMODEL_API_KEY`, `FINMODEL_MODEL`) that runs any OpenAI-compatible model (DeepSeek, OpenAI, OpenRouter, Gemini OpenAI-compat, Ollama) on T1–T5 under both harnesses and logs `Pass@1`, turns, input/output tokens, wall-clock seconds, and silent failures into a side-by-side JSON + Markdown scoreboard. Also supports `--grade-only` so workbooks produced by any external agent CLI can be graded on the exact same rubric.

## Prerequisites
- Phase 16 (`P16A`–`P16C`) completed and verified (`blood.exe check`, `lint`, `test` all pass; release `hemo.exe` built with 48 functions and 32 commands).
- Python 3 + `openpyxl` available on PATH (verified: Python 3.14 + `openpyxl 3.1.5`).

## Allowed Files
- `benchmarks/finmodel_bench/README.md` (new)
- `benchmarks/finmodel_bench/tasks.json` (new — T1–T5 metadata, prompts, verification thresholds)
- `benchmarks/finmodel_bench/agent_guide_hemo.md` (new — concise `<= 1,500`-token Hemogrid Agent Guide documenting `.hemo 1` syntax, `hemo` CLI, `--stdin`, `--compact`, `capabilities`, `inspect`/`explain`)
- `benchmarks/finmodel_bench/generate_seeds.py` (new — generates deterministic T4 broken seed & T5 baseline seed in both `.hemo` and `.xlsx`, plus golden reference solutions for grading self-tests)
- `benchmarks/finmodel_bench/grade.py` (new — automated grader for both `.hemo` via `hemo.exe` and `.xlsx` via `openpyxl` + optional COM recalc; outputs structured JSON verdict)
- `benchmarks/finmodel_bench/run_agent_eval.py` (new — pluggable OpenAI-compatible tool-use runner + `--grade-only` + `--self-test` + Markdown/JSON scoreboard generator)
- `.gitignore` (ignore `benchmarks/finmodel_bench/runs/` and generated seed/temp outputs if needed)
- `HANDOFF_LOG.md`

Do NOT modify `src/`, `tests/`, or `docs/CONTRACTS.md` in this task.

## Requirements

### 1. Concise Hemogrid Agent Guide (`benchmarks/finmodel_bench/agent_guide_hemo.md`)
- Keep strictly `<= 1,500` tokens (verify character count `<= 5,500` chars).
- Give an LLM everything it needs to succeed on first pass:
  - `.hemo 1` syntax (header, sheets, cell types, range `format`, `width`/`height`).
  - Core `hemo` CLI commands (`check`, `read --compact`, `inspect`, `explain`, `mutate --stdin` / `--script`, `capabilities`, `format`).
  - Structural commands (`row-insert`, `row-delete`, `col-insert`, `col-delete`).
  - Quick self-verification loop: edit/mutate -> `hemo check` -> `hemo read --compact` -> `hemo explain` on any error.

### 2. Deterministic Seed & Reference Generator (`benchmarks/finmodel_bench/generate_seeds.py`)
Generate under `benchmarks/finmodel_bench/seeds/` (and `benchmarks/finmodel_bench/golden/` for grader self-tests):
- **T4 Broken Seed (`t4_broken.hemo` & `t4_broken.xlsx`):** 3-sheet model (`Assumptions`, `Operations`, `Summary`) containing 3 planted defects:
  1. A hidden cross-sheet circular reference (`#CIRC!`).
  2. A `#DIV/0!` error originating on `Assumptions` propagating to `Summary`.
  3. A sign flip in Operating Cash Flow (`-Depreciation` instead of `+Depreciation`).
- **T5 Baseline Seed (`t5_baseline.hemo` & `t5_baseline.xlsx`):** Clean 5-sheet 3-Statement + DCF model (matching `finmodel_test.blood` assumptions) ready for structural row/column insertion and tax-rate revision.
- **Golden Reference Solutions (`t1_ref..t5_ref` in both `.hemo` and `.xlsx`):** Used by `--self-test` to prove every grader passes valid solutions and rejects broken/hardcoded ones!

### 3. Automated Grader (`benchmarks/finmodel_bench/grade.py`)
Must support:
```text
python benchmarks/finmodel_bench/grade.py --task T1 --harness hemogrid --file <path.hemo>
python benchmarks/finmodel_bench/grade.py --task T1 --harness xlsx --file <path.xlsx>
```
For every task `T1`–`T5`, check and return structured JSON (`ok`, `task`, `harness`, `checks_passed`, `checks_total`, `silent_failure`, `formula_integrity_ok`, `numeric_ok`, `sensitivity_ok`, `corruption_or_error`, `details`):
- **Hemogrid grading:**
  - Runs `hemo.exe check <file>` (must exit 0, 0 diagnostics).
  - Reads computed values AND raw formula strings via `hemo.exe read <file> --range ... --sheet ...`.
  - **Formula Integrity:** Asserts derived output cells contain formulas (`=`), NOT hardcoded numbers (flags `silent_failure: true` if numbers match but formulas are missing!).
  - **Live Sensitivity Check:** Copies `<file>` to a temp file, mutates a key driver via `hemo.exe mutate` (e.g. revenue growth or WACC), re-runs `hemo.exe check` + `hemo.exe read`, and asserts dependent outputs move in the exact expected direction/amount (and Balance Sheet still ties out to `0.0` on T2/T5!).
- **`.xlsx` grading:**
  - Opens workbook with `openpyxl` (`data_only=False` to check formulas, `data_only=True` to check cached values — flags `silent_failure: true` if cached values are missing/`None` or stale!).
  - Optionally triggers recalculation via local desktop COM if `--recalc-com` is passed (and gracefully reports if cached values were absent without recalc—directly exposing a real `.xlsx` agent failure mode!).
  - Runs the same numeric + formula-integrity assertions as Hemogrid.

### 4. Pluggable Agent Runner & Self-Test (`benchmarks/finmodel_bench/run_agent_eval.py`)
- Uses Python standard library `urllib.request` (zero extra pip dependencies beyond `openpyxl`) to talk to any OpenAI-compatible `/chat/completions` endpoint configured via:
  - `FINMODEL_API_BASE` (default `https://api.openai.com/v1`)
  - `FINMODEL_API_KEY`
  - `FINMODEL_MODEL`
- Provides a clean, sandboxed tool-call loop per task (`run_shell`, `read_file`, `write_file`) with max turns cap (default 20), recording:
  - `pass_at_1` (bool), `turns`, `prompt_tokens`, `completion_tokens`, `total_tokens`, `wall_seconds`, `silent_failure`, `corruption_events`, and `grader_result`.
- Supports `--self-test` (runs **without any API key**):
  1. Generates all seeds and golden `.hemo` + `.xlsx` references.
  2. Grades every golden reference (`T1`–`T5`) and asserts `ok == true` for all 5 Hemogrid references.
  3. Grades a deliberately broken/hardcoded decoy for each task and asserts `ok == false` (and `silent_failure == true` on the hardcoded decoy!), proving the graders have zero false positives!
- Supports `--grade-only <dir>` to score workbooks produced externally and emit `scoreboard.json` + `scoreboard.md`.

### 5. Hygiene
- Use neutral naming (`xlsx`, `xlsx_com`, `openpyxl`, `hemogrid`) in scripts, variables, and JSON keys. Do NOT put forbidden legacy product names in script filenames or package names, and strictly NO mouse/pointer code.

## Evaluation & Verification Criteria
1. `python benchmarks/finmodel_bench/run_agent_eval.py --self-test` -> exit 0; all 5 golden Hemogrid references PASS (`T1`–`T5` `ok: true`), all 5 broken/hardcoded decoys FAIL (`ok: false`, hardcoded decoys flagged `silent_failure: true`).
2. `hemo.exe check` exits 0 on all 5 golden `.hemo` references and exits 1 (with expected diagnostics) on `t4_broken.hemo`.
3. Verify `benchmarks/finmodel_bench/agent_guide_hemo.md` is `<= 5,500` characters (`<= 1,500` tokens).
4. `blood.exe check`, `blood.exe lint`, `blood.exe test` -> 370 passed, 0 failed, 0 skipped (untouched).
5. Append handoff entry with `--self-test` summary to `HANDOFF_LOG.md`.
