# FinModel-Bench

FinModel-Bench is a reproducible, two-layer evaluation suite that measures how well
an AI agent or LLM builds and revises multi-sheet financial models with **Hemogrid**
(`.grid` + `hemo` CLI) versus **.xlsx + Python** (`openpyxl` + optional local desktop
COM recalculation).

## Layer 1: Deterministic core (no API key required)

| Piece | Purpose |
|---|---|
| `tasks.json` | T1–T5 metadata, tolerance/thresholds, verification drivers, and prompts for both harnesses. |
| `generate_seeds.py` | Deterministic generator for seeds, golden references, and .xlsx counterparts. |
| `grade.py` | Automated grader for `hemogrid` and `xlsx` harnesses with structured JSON verdict. |
| `run_agent_eval.py --self-test` | Generates artifacts, proves all 5 Hemogrid goldens pass, and proves broken + hardcoded decoys are rejected. |
| `agent_guide_hemo.md` | Concise Hemogrid agent guide (5312 chars / ~1328 tokens, <= 5500 chars / <= 1500 tokens target). |

Generated directories (gitignored; recreate at any time):

- `seeds/`: `t4_broken.{hemo,xlsx}` (3-sheet broken audit seed) and
  `t5_baseline.{hemo,xlsx}` (clean 5-sheet 3-statement + DCF baseline).
- `golden/`: `t1_ref..t5_ref.{hemo,xlsx}` golden reference solutions.
- `runs/`: agent runs, self-test decoys, and `--grade-only` scoreboards.

```powershell
python benchmarks\finmodel_bench\generate_seeds.py
python benchmarks\finmodel_bench\run_agent_eval.py --self-test
```

`--self-test` exits `0` only when all of these hold:

1. `seeds/t4_broken.grid` fails `hemo check` with exit `1` and `E_CIRCULAR_REF`.
2. All 5 golden Hemogrid references (`t1_ref.grid..t5_ref.grid`) grade `ok: true`
   with clean `hemo check`, formula integrity, numeric match, and live sensitivity.
3. All 5 broken decoys grade `ok: false` (formulas intact, wrong numbers; T4 uses the
   broken seed and reports `corruption_or_error: true`).
4. All 5 hardcoded decoys grade `ok: false` with `silent_failure: true` and
   `formula_integrity_ok: false` even though their numeric values match.

Expected self-test pattern: 5/5 golden `ok=true` (`T1 199/199`, `T2 324/324`,
`T3 291/291`, `T4 86/86`, `T5 758/758`), 5/5 broken `ok=false`, 5/5 hardcoded
`ok=false` + `silent_failure=true`.

### Task tiers

| ID | Task | Required sheets | Key checks / live driver |
|---|---|---|---|
| T1 | 12-Month Operating Budget & Variance | Budget | Formulas in D2:E14 and B14:C14; currency/percent formats; mutate `Budget!B2 -> 14000`. |
| T2 | 3-Year Linked 3-Statement Model | Assumptions, IncomeStatement, BalanceSheet, CashFlow | Full chain formulas; Balance Check `B9:D9 == 0.0`; mutate `Assumptions!B3 -> 0.12` and retain tie-out. |
| T3 | 5-Year Unlevered FCF DCF + Sensitivity + IRR | Assumptions, DCF, Sensitivity | DCF formulas, IRR, 5x5 WACC/growth grid formulas; mutate `Assumptions!B3 -> 0.12` and `Sensitivity!B1 -> 0.085`. |
| T4 | Audit & Debug broken model | Assumptions, Operations, Summary | Fix cross-sheet circular ref (`Operations!B12 <-> Summary!B9`), `#DIV/0!` root (`Assumptions!B8 = 500`), sign flip (`Operations!B11 = B10+B7`); mutate `Assumptions!B2 -> 12000`. |
| T5 | Analyst Structural Revision | Assumptions, IncomeStatement, BalanceSheet, CashFlow, DCF | Insert Other OpEx row 6, extend year 6 column G, tax rate 0.30, formulas/refs preserved, Balance Check `B9:G9 == 0.0`, `hemo explain` EBITDA precedents; mutate `Assumptions!B6 -> 0.28`. |

### Grader (`grade.py`)

```powershell
python benchmarks\finmodel_bench\grade.py --task T1 --harness hemogrid --file benchmarks\finmodel_bench\golden\t1_ref.grid
python benchmarks\finmodel_bench\grade.py --task T1 --harness xlsx --file path\to\answer.xlsx [--recalc-com]
```

JSON verdict keys: `ok`, `task`, `harness`, `checks_passed`, `checks_total`,
`silent_failure`, `formula_integrity_ok`, `numeric_ok`, `sensitivity_ok`,
`corruption_or_error`, `details` (failures list, diagnostics, expected/override data).
Exit code is `0` when `ok` is true and `1` otherwise.

- **Hemogrid harness:** runs `hemo check` (exit 0, 0 diagnostics), reads computed
  values and raw formulas/styles via `hemo read --range ... --sheet ...`, asserts
  derived cells contain formulas (missing formulas with matching numbers set
  `silent_failure: true`), rejects `#REF!` literals/error values, verifies styles for
  T1, runs `hemo explain` on T5 EBITDA, then copies the file to a temp path,
  mutates driver cells with `hemo mutate --stdin`, re-runs `hemo check` + `hemo read`,
  and compares every numeric cell (plus balance tie-out) against the analytic
  Python model in `generate_seeds.py`.
- **.xlsx harness:** opens the workbook with `openpyxl` twice (`data_only=False` for
  formulas, `data_only=True` for cached values). Missing/None cached values or
  cached mismatches are flagged `silent_failure: true`. Pass `--recalc-com` to recalc
  a temp copy through the locally registered desktop COM handler before grading and
  to enable the live sensitivity check (openpyxl alone cannot calculate). Without
  cached values or `--recalc-com`, the grader honestly returns `ok: false`,
  `silent_failure: true`, `numeric_ok: false`, and a failed sensitivity check.
- `--recalc-com` is opt-in and uses the registered `.xlsx` desktop COM application
  (no extra Python dependency). If no local COM calc engine exists, the grader
  records the recalc failure in `details` and keeps the honest cached-value verdict.

## Layer 2: Pluggable LLM runner

Configure any OpenAI-compatible `/chat/completions` endpoint with environment
variables:

- `FINMODEL_API_BASE` (default `https://api.openai.com/v1`)
- `FINMODEL_API_KEY`
- `FINMODEL_MODEL`

```powershell
python benchmarks\finmodel_bench\run_agent_eval.py --task T1 --harness hemogrid --model <model>
python benchmarks\finmodel_bench\run_agent_eval.py --all --harness both --model <model> --runs 3
```

The runner builds a per-task workspace under `runs/<run_id>/<task>_<harness>/work`,
copies the task seed (T4/T5) as `seed.<ext>`, exposes three OpenAI-format tools —
`run_shell`, `read_file`, `write_file` — with paths jailed to the working directory,
a 60 s shell timeout, truncated tool output, and a `max_turns` cap (default 20).
For Hemogrid tasks the system prompt embeds `agent_guide_hemo.md`; `hemo.exe` is on
`PATH` for `run_shell`. The agent's deliverable is `answer.grid` or `answer.xlsx`.

Each run writes `result.json` with: `pass_at_1`, `turns`, `prompt_tokens`,
`completion_tokens`, `total_tokens`, `wall_seconds`, `silent_failure`,
`corruption_events` (grader `corruption_or_error` plus missing deliverable),
`grader_result`, `tool_calls`, `api_errors`. `corruption_events` is therefore 0 for
a clean verified workbook and 1+ for corrupt/errored or missing outputs.

### Grade externally produced workbooks

```powershell
python benchmarks\finmodel_bench\run_agent_eval.py --grade-only <dir> [--recalc-com]
```

Scans `<dir>` (recursively) for `.grid`/`.xlsx` files whose name contains a task id
(`t1`..`t5`, e.g. `t1.grid`, `T2_agent.xlsx`), grades the first match per
task/harness, writes `scoreboard.json` + `scoreboard.md` into `<dir>`, and prints the
summary JSON. Use `--recalc-com` to recalculate `.xlsx` candidates during scoring.

## Determinism & constraints

- Python stdlib + `openpyxl` only; no other pip dependencies.
- Seeds/goldens use fixed inputs, fixed document properties and normalized `.xlsx`
  zip timestamps. No timestamps or randomness are embedded in generated files.
- All model values are verified analytically by the Python model in
  `generate_seeds.py`, so grading is independent of `hemo` output caching.
- Neutral naming only (`hemogrid`, `xlsx`, `recalc_com`, `openpyxl`); keyboard/headless
  interfaces only, no pointer-based tooling.
