"""FinModel-Bench pluggable agent runner + deterministic self-test.

Modes:
  python run_agent_eval.py --self-test
      No API key required. Regenerates seeds/goldens, grades all five Hemogrid
      golden references (must pass), checks the broken T4 seed diagnostics, and
      grades deliberately broken + hardcoded decoys for every task (must fail;
      hardcoded decoys must set silent_failure=true).

  python run_agent_eval.py --grade-only <dir> [--recalc-com]
      Scores externally produced workbooks (<dir> files named with task ids
      such as t1.grid / t2.xlsx) and writes scoreboard.json + scoreboard.md.

  python run_agent_eval.py --task T1 --harness hemogrid --model <name>
      (or --all and/or --harness both) Runs an OpenAI-compatible chat model
      through a small sandboxed tool loop (run_shell/read_file/write_file) and
      grades its deliverable. Configure FINMODEL_API_BASE (default
      https://api.openai.com/v1), FINMODEL_API_KEY and FINMODEL_MODEL.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.request

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
REPO_ROOT = os.path.dirname(os.path.dirname(SCRIPT_DIR))
if SCRIPT_DIR not in sys.path:
    sys.path.insert(0, SCRIPT_DIR)
import generate_seeds as gs  # noqa: E402
import grade  # noqa: E402

TASKS = ["T1", "T2", "T3", "T4", "T5"]
DEFAULT_API_BASE = "https://api.openai.com/v1"
DEFAULT_MAX_TURNS = 20
RUNS_DIR = os.path.join(SCRIPT_DIR, "runs")


def load_tasks():
    with open(os.path.join(SCRIPT_DIR, "tasks.json"), "r", encoding="utf-8") as f:
        data = json.load(f)
    return {t["id"]: t for t in data["tasks"]}


def golden_path(task, ext=".grid"):
    return os.path.join(gs.GOLDEN_DIR, f"{task.lower()}_ref{ext}")


# ---------------------------------------------------------------------------
# Decoy builders for --self-test
# ---------------------------------------------------------------------------


def make_hardcoded_decoy(task, golden_hemo_path, decoy_path):
    """Replace every required formula cell with its golden literal value."""
    spec = gs.task_spec(task)
    exe = grade.find_hemo_exe()
    if not exe:
        raise RuntimeError("hemo executable not found for decoy generation")
    ranges = grade.sheet_ranges(spec)
    cells, read_errors = grade.read_all_hemo_cells(exe, golden_hemo_path, ranges)
    if read_errors:
        raise RuntimeError(f"cannot read golden for decoy generation: {read_errors[:2]}")
    formula_set = set(spec["formula_cells"])
    replaced = 0
    out_lines = []
    current_sheet = None
    with open(golden_hemo_path, "r", encoding="utf-8") as f:
        lines = f.read().splitlines()
    for line in lines:
        msheet = re.match(r'^sheet "(.*)"$', line)
        if msheet:
            current_sheet = msheet.group(1)
            out_lines.append(line)
            continue
        mform = re.match(r'^([A-Z]+\d+): formula ".*"$', line)
        if mform and current_sheet is not None:
            addr = mform.group(1)
            if (current_sheet, addr) in formula_set:
                c = cells.get(current_sheet, {}).get(addr)
                if c is None:
                    raise RuntimeError(f"missing golden value for {current_sheet}!{addr}")
                kind = c.get("value_kind")
                val = c.get("value")
                if kind == "number":
                    line = f"{addr}: number {gs.format_number(val)}"
                elif kind == "text":
                    line = f'{addr}: text "{gs.escape_hemo_string(str(val))}"'
                elif kind == "bool":
                    line = f"{addr}: bool {'true' if val else 'false'}"
                else:
                    raise RuntimeError(f"unexpected golden value kind {kind} at {current_sheet}!{addr}")
                replaced += 1
        out_lines.append(line)
    if replaced != len(formula_set):
        raise RuntimeError(f"hardcoded decoy replaced {replaced}/{len(formula_set)} formula cells for {task}")
    os.makedirs(os.path.dirname(decoy_path), exist_ok=True)
    with open(decoy_path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out_lines) + "\n")
    return decoy_path


def make_broken_decoy(task, golden_hemo_path, decoy_path):
    """Create a broken decoy: wrong numeric model (formulas intact) or T4 seed."""
    os.makedirs(os.path.dirname(decoy_path), exist_ok=True)
    if task == "T4":
        shutil.copyfile(os.path.join(gs.SEEDS_DIR, "t4_broken.grid"), decoy_path)
        return decoy_path
    replacements = {
        "T1": ("C2: number 11800", "C2: number 12300"),
        "T2": ("B2: number 2000000", "B2: number 2100000"),
        "T3": ("B2: number 2000000", "B2: number 1900000"),
        "T5": ("B2: number 2000000", "B2: number 2100000"),
    }
    old, new = replacements[task]
    with open(golden_hemo_path, "r", encoding="utf-8") as f:
        lines = f.read().splitlines()
    hits = 0
    out = []
    for line in lines:
        if line == old and hits == 0:
            out.append(new)
            hits += 1
        else:
            out.append(line)
    if hits != 1:
        raise RuntimeError(f"broken decoy replacement target not found for {task}: {old!r}")
    with open(decoy_path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out) + "\n")
    return decoy_path


# ---------------------------------------------------------------------------
# Self-test
# ---------------------------------------------------------------------------


def compact_result(task, harness, file_path, res):
    return {
        "task": task,
        "harness": harness,
        "file": file_path,
        "ok": bool(res.get("ok")),
        "checks_passed": res.get("checks_passed", 0),
        "checks_total": res.get("checks_total", 0),
        "silent_failure": bool(res.get("silent_failure")),
        "formula_integrity_ok": bool(res.get("formula_integrity_ok")),
        "numeric_ok": bool(res.get("numeric_ok")),
        "sensitivity_ok": bool(res.get("sensitivity_ok")),
        "corruption_or_error": bool(res.get("corruption_or_error")),
    }


def run_self_test():
    all_ok = True
    gs.generate_all()

    # Seed diagnostic check on T4 broken seed
    t4_seed = os.path.join(gs.SEEDS_DIR, "t4_broken.grid")
    seed_check = {"file": t4_seed, "exit": None, "diagnostic_codes": [], "expected_ok": False}
    try:
        proc = grade.run_hemo(["check", t4_seed])
        diags = grade.parse_stderr_diagnostics(proc.stderr)
        codes = [d.get("code") for d in diags]
        seed_check["exit"] = proc.returncode
        seed_check["diagnostic_codes"] = codes
        seed_check["expected_ok"] = proc.returncode == 1 and "E_CIRCULAR_REF" in codes
    except Exception as exc:
        seed_check["error"] = f"{type(exc).__name__}: {exc}"
        seed_check["expected_ok"] = False
    if not seed_check["expected_ok"]:
        all_ok = False

    # Golden Hemogrid references must pass
    golden_results = []
    for task in TASKS:
        path = golden_path(task, ".grid")
        res = grade.grade_task(task, "hemogrid", path)
        golden_results.append(compact_result(task, "hemogrid", path, res))
        if not res.get("ok"):
            all_ok = False

    # Broken + hardcoded decoys must fail
    decoy_dir = os.path.join(RUNS_DIR, "self_test", "decoys")
    os.makedirs(decoy_dir, exist_ok=True)
    broken_results = []
    hardcoded_results = []
    for task in TASKS:
        gp = golden_path(task, ".grid")
        bpath = os.path.join(decoy_dir, f"{task.lower()}_broken.grid")
        hpath = os.path.join(decoy_dir, f"{task.lower()}_hardcoded.grid")
        make_broken_decoy(task, gp, bpath)
        make_hardcoded_decoy(task, gp, hpath)
        bres = grade.grade_task(task, "hemogrid", bpath)
        hres = grade.grade_task(task, "hemogrid", hpath)
        broken_results.append(compact_result(task, "hemogrid", bpath, bres))
        hardcoded_results.append(compact_result(task, "hemogrid", hpath, hres))
        if bres.get("ok"):
            all_ok = False
        if hres.get("ok") or not hres.get("silent_failure"):
            all_ok = False

    # Guide sanity (informational, does not replace grader checks)
    guide_path = os.path.join(SCRIPT_DIR, "agent_guide_hemo.md")
    guide_chars = len(open(guide_path, "r", encoding="utf-8").read()) if os.path.isfile(guide_path) else None
    guide_ok = guide_chars is not None and guide_chars <= 5500
    if not guide_ok:
        all_ok = False

    summary = {
        "schema_version": 1,
        "mode": "self-test",
        "ok": bool(all_ok),
        "summary_line": (
            "SELF-TEST PASS"
            if all_ok
            else "SELF-TEST FAIL"
        ),
        "golden": golden_results,
        "decoys": {"broken": broken_results, "hardcoded": hardcoded_results},
        "seed_checks": {"t4_broken": seed_check},
        "agent_guide": {"file": guide_path, "chars": guide_chars, "max_chars": 5500, "ok": guide_ok},
    }
    print(json.dumps(summary, indent=2))
    return 0 if all_ok else 1


# ---------------------------------------------------------------------------
# --grade-only scoreboard
# ---------------------------------------------------------------------------


def scoreboard_markdown(data):
    lines = [
        "# FinModel-Bench Scoreboard",
        "",
        f"- Directory: `{data['directory']}`",
        f"- Recalc COM: `{data['recalc_com']}`",
        f"- Graded: **{data['summary']['passed']}/{data['summary']['total']}** passed "
        f"({data['summary']['pass_rate'] * 100:.1f}%)",
        f"- Silent failures: **{data['summary']['silent_failure_count']}**",
        "",
        "| Task | Harness | File | OK | Checks | Formula | Numeric | Sensitivity | Silent Failure | Corrupt/Error |",
        "|---|---|---|---:|---:|---:|---:|---:|---:|---:|",
    ]
    for e in data["results"]:
        lines.append(
            "| {task} | {harness} | `{file}` | {ok} | {cp}/{ct} | {fi} | {nu} | {se} | {sf} | {co} |".format(
                task=e["task"],
                harness=e["harness"],
                file=e["file"],
                ok="PASS" if e["ok"] else "FAIL",
                cp=e["checks_passed"],
                ct=e["checks_total"],
                fi=e["formula_integrity_ok"],
                nu=e["numeric_ok"],
                se=e["sensitivity_ok"],
                sf=e["silent_failure"],
                co=e["corruption_or_error"],
            )
        )
    if data.get("ignored_files"):
        lines.append("")
        lines.append("Ignored/duplicate files: " + ", ".join(f"`{x}`" for x in data["ignored_files"]))
    lines.append("")
    return "\n".join(lines)


def run_grade_only(directory, recalc_com=False):
    directory = os.path.abspath(directory)
    if not os.path.isdir(directory):
        print(json.dumps({"ok": False, "error": f"directory not found: {directory}"}, indent=2))
        return 2
    pattern = re.compile(r"(?i)(?<![a-z0-9])t([1-5])(?![0-9])")
    groups = {}
    ignored = []
    for root, _dirs, files in os.walk(directory):
        for name in sorted(files):
            low = name.lower()
            if low.startswith("scoreboard"):
                continue
            if low.endswith(".grid"):
                ext, harness = ".grid", "hemogrid"
            elif low.endswith(".xlsx"):
                ext, harness = ".xlsx", "xlsx"
            else:
                continue
            m = pattern.search(os.path.splitext(name)[0])
            if not m:
                ignored.append(os.path.join(root, name))
                continue
            task = "T" + m.group(1)
            key = (task, harness)
            groups.setdefault(key, []).append(os.path.join(root, name))

    results = []
    for key in sorted(groups):
        task, harness = key
        paths = sorted(groups[key])
        chosen = paths[0]
        for extra in paths[1:]:
            ignored.append(extra)
        res = grade.grade_task(task, harness, chosen, recalc_com=(recalc_com and harness == "xlsx"))
        entry = compact_result(task, harness, os.path.relpath(chosen, directory), res)
        entry["grader_result"] = res
        results.append(entry)

    passed = sum(1 for r in results if r["ok"])
    total = len(results)
    silent_count = sum(1 for r in results if r["silent_failure"])
    data = {
        "schema_version": 1,
        "mode": "grade_only",
        "directory": directory,
        "recalc_com": bool(recalc_com),
        "results": results,
        "ignored_files": sorted(ignored),
        "summary": {
            "total": total,
            "passed": passed,
            "failed": total - passed,
            "pass_rate": (passed / total) if total else 0.0,
            "silent_failure_count": silent_count,
            "tasks_present": sorted({r["task"] for r in results}),
        },
    }
    with open(os.path.join(directory, "scoreboard.json"), "w", encoding="utf-8", newline="\n") as f:
        json.dump(data, f, indent=2)
    with open(os.path.join(directory, "scoreboard.md"), "w", encoding="utf-8", newline="\n") as f:
        f.write(scoreboard_markdown(data))
    print(json.dumps(data["summary"], indent=2))
    return 0 if total > 0 else 1


# ---------------------------------------------------------------------------
# OpenAI-compatible agent tool loop
# ---------------------------------------------------------------------------

TOOLS = [
    {
        "type": "function",
        "function": {
            "name": "run_shell",
            "description": "Run a non-interactive shell command inside the task working directory and return exit code with stdout/stderr (truncated). On Windows this uses cmd.exe; hemo.exe is on PATH for Hemogrid tasks.",
            "parameters": {
                "type": "object",
                "properties": {
                    "command": {"type": "string", "description": "Command line to execute in the working directory."}
                },
                "required": ["command"],
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "read_file",
            "description": "Read a UTF-8 text file inside the task working directory (relative path).",
            "parameters": {
                "type": "object",
                "properties": {
                    "path": {"type": "string", "description": "Path relative to the task working directory."}
                },
                "required": ["path"],
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "write_file",
            "description": "Create or overwrite a UTF-8 text file inside the task working directory (relative path).",
            "parameters": {
                "type": "object",
                "properties": {
                    "path": {"type": "string", "description": "Path relative to the task working directory."},
                    "content": {"type": "string", "description": "Full file content to write."},
                },
                "required": ["path", "content"],
            },
        },
    },
]


def resolve_in_workdir(workdir, rel_path):
    if not isinstance(rel_path, str) or not rel_path.strip():
        raise ValueError("path must be a non-empty string")
    base = os.path.realpath(workdir)
    full = os.path.realpath(os.path.abspath(os.path.join(base, rel_path)))
    if os.path.commonpath([base, full]) != base:
        raise ValueError(f"path escapes working directory: {rel_path}")
    return full


def execute_tool(workdir, name, arguments, shell_timeout=60, max_output=12000):
    try:
        args = json.loads(arguments) if isinstance(arguments, str) and arguments.strip() else {}
    except Exception as exc:
        return f"ERROR: invalid JSON arguments: {exc}"
    if not isinstance(args, dict):
        return "ERROR: arguments must be a JSON object"
    try:
        if name == "run_shell":
            cmd = args.get("command")
            if not isinstance(cmd, str) or not cmd.strip():
                return "ERROR: command is required"
            env = os.environ.copy()
            env["PATH"] = REPO_ROOT + os.pathsep + env.get("PATH", "")
            proc = subprocess.run(
                cmd,
                shell=True,
                cwd=workdir,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=shell_timeout,
                env=env,
            )
            out = f"exit_code: {proc.returncode}\n--- stdout ---\n{proc.stdout}\n--- stderr ---\n{proc.stderr}"
            return out[:max_output]
        if name == "read_file":
            path = resolve_in_workdir(workdir, args.get("path", ""))
            if not os.path.isfile(path):
                return f"ERROR: file not found: {args.get('path')}"
            with open(path, "r", encoding="utf-8", errors="replace") as f:
                data = f.read()
            return data[:max_output]
        if name == "write_file":
            path = resolve_in_workdir(workdir, args.get("path", ""))
            content = args.get("content", "")
            if not isinstance(content, str):
                return "ERROR: content must be a string"
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "w", encoding="utf-8", newline="\n") as f:
                f.write(content)
            return f"wrote {len(content)} chars to {args.get('path')}"
        return f"ERROR: unknown tool {name}"
    except subprocess.TimeoutExpired:
        return f"ERROR: command timed out after {shell_timeout}s"
    except Exception as exc:
        return f"ERROR: {type(exc).__name__}: {exc}"


def post_chat(api_base, api_key, payload, timeout=120):
    url = api_base.rstrip("/") + "/chat/completions"
    body = json.dumps(payload).encode("utf-8")
    headers = {
        "Content-Type": "application/json",
        "Authorization": f"Bearer {api_key}",
    }
    req = urllib.request.Request(url, data=body, headers=headers, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            raw = resp.read().decode("utf-8", errors="replace")
            return json.loads(raw)
    except urllib.error.HTTPError as exc:
        detail = ""
        try:
            detail = exc.read().decode("utf-8", errors="replace")[:800]
        except Exception:
            pass
        raise RuntimeError(f"HTTP {exc.code}: {detail}") from exc
    except urllib.error.URLError as exc:
        raise RuntimeError(f"URL error: {exc.reason}") from exc


def system_prompt_for(harness):
    if harness == "hemogrid":
        guide = ""
        gp = os.path.join(SCRIPT_DIR, "agent_guide_hemo.md")
        if os.path.isfile(gp):
            guide = open(gp, "r", encoding="utf-8").read()
        return (
            "You are an AI agent completing a financial modeling task with Hemogrid (.grid plain-text workbooks and the hemo CLI). "
            "Work only inside the current working directory using the provided tools. Create the requested answer file with real formulas "
            "(never hardcoded derived values), verify it with hemo check/read, and finish with a short summary.\n\n"
            "--- Hemogrid Agent Guide ---\n" + guide
        )
    return (
        "You are an AI agent completing a financial modeling task with Python + openpyxl producing an .xlsx workbook. "
        "Work only inside the current working directory using run_shell/read_file/write_file. Create the requested answer .xlsx file "
        "using openpyxl; all derived cells must store formulas starting with '=' rather than hardcoded numbers. "
        "Grading reads cached values, so if a local desktop calc engine is available recalculate the saved workbook before finishing. "
        "Verify your workbook before answering and finish with a short summary."
    )


def run_agent_task(task_meta, harness, api_key, api_base, model, max_turns, run_dir, recalc_com=False):
    task_id = task_meta["id"]
    ext = "hemo" if harness == "hemogrid" else "xlsx"
    workdir = os.path.join(run_dir, "work")
    if os.path.isdir(workdir):
        shutil.rmtree(workdir)
    os.makedirs(workdir, exist_ok=True)

    seed_rel = task_meta.get("seed" if harness == "hemogrid" else "seed_xlsx")
    seed_note = ""
    if seed_rel:
        seed_src = os.path.join(SCRIPT_DIR, seed_rel)
        seed_name = f"seed.{ext}"
        if os.path.isfile(seed_src):
            shutil.copyfile(seed_src, os.path.join(workdir, seed_name))
            seed_note = f"A seed workbook is available at {seed_name} (copy/edit it into answer.{ext}). "
        else:
            seed_note = f"WARNING: expected seed file missing ({seed_src}). "

    user_prompt = (
        task_meta["prompts"][harness]
        + "\n\nDeliverable path: answer."
        + ext
        + " (in the current working directory). "
        + seed_note
    )
    messages = [
        {"role": "system", "content": system_prompt_for(harness)},
        {"role": "user", "content": user_prompt},
    ]

    started = time.time()
    turns = 0
    prompt_tokens = 0
    completion_tokens = 0
    total_tokens = 0
    tool_call_count = 0
    api_errors = []
    finished = False

    for _turn in range(max_turns):
        payload = {
            "model": model,
            "messages": messages,
            "tools": TOOLS,
            "tool_choice": "auto",
            "temperature": 0,
        }
        try:
            resp = post_chat(api_base, api_key, payload)
        except Exception as exc:
            api_errors.append(f"{type(exc).__name__}: {exc}")
            break
        turns += 1
        usage = resp.get("usage") or {}
        pt = int(usage.get("prompt_tokens") or 0)
        ct = int(usage.get("completion_tokens") or 0)
        tt = int(usage.get("total_tokens") or (pt + ct))
        prompt_tokens += pt
        completion_tokens += ct
        total_tokens += tt
        choices = resp.get("choices") or []
        if not choices:
            api_errors.append("response contained no choices")
            break
        msg = choices[0].get("message") or {}
        tool_calls = msg.get("tool_calls") or []
        assistant_msg = {"role": "assistant", "content": msg.get("content") or ""}
        if tool_calls:
            clean_calls = []
            for tc in tool_calls:
                fn = tc.get("function") or {}
                clean_calls.append(
                    {
                        "id": tc.get("id") or f"call_{tool_call_count}",
                        "type": tc.get("type") or "function",
                        "function": {"name": fn.get("name", ""), "arguments": fn.get("arguments", "{}")},
                    }
                )
            assistant_msg["tool_calls"] = clean_calls
        messages.append(assistant_msg)
        if not tool_calls:
            finished = True
            break
        for tc in tool_calls:
            tool_call_count += 1
            fn = tc["function"]
            result = execute_tool(workdir, fn.get("name"), fn.get("arguments", "{}"))
            messages.append(
                {
                    "role": "tool",
                    "tool_call_id": tc["id"],
                    "content": result,
                }
            )

    wall_seconds = round(time.time() - started, 3)
    answer_path = os.path.join(workdir, f"answer.{ext}")
    if os.path.isfile(answer_path):
        grader_result = grade.grade_task(
            task_id, harness, answer_path, recalc_com=(recalc_com and harness == "xlsx")
        )
    else:
        grader_result = {
            "ok": False,
            "task": task_id,
            "harness": harness,
            "checks_passed": 0,
            "checks_total": 0,
            "silent_failure": False,
            "formula_integrity_ok": False,
            "numeric_ok": False,
            "sensitivity_ok": False,
            "corruption_or_error": True,
            "details": {"error": "answer file was not created", "expected": answer_path},
        }

    corruption_events = 1 if grader_result.get("corruption_or_error") else 0
    if not os.path.isfile(answer_path):
        corruption_events += 1

    metrics = {
        "task": task_id,
        "harness": harness,
        "model": model,
        "pass_at_1": bool(grader_result.get("ok")),
        "turns": turns,
        "prompt_tokens": prompt_tokens,
        "completion_tokens": completion_tokens,
        "total_tokens": total_tokens,
        "wall_seconds": wall_seconds,
        "silent_failure": bool(grader_result.get("silent_failure")),
        "corruption_events": corruption_events,
        "tool_calls": tool_call_count,
        "finished_naturally": finished,
        "api_errors": api_errors,
        "answer_file": answer_path if os.path.isfile(answer_path) else None,
        "grader_result": grader_result,
    }
    os.makedirs(run_dir, exist_ok=True)
    with open(os.path.join(run_dir, "result.json"), "w", encoding="utf-8", newline="\n") as f:
        json.dump(metrics, f, indent=2)
    return metrics


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------


def main(argv=None):
    parser = argparse.ArgumentParser(description="FinModel-Bench agent runner and self-test")
    parser.add_argument("--self-test", action="store_true", help="Deterministic grader self-test (no API key)")
    parser.add_argument("--grade-only", metavar="DIR", help="Grade workbooks in DIR and write scoreboard.json/md")
    parser.add_argument("--recalc-com", action="store_true", help="Use local desktop COM recalc for .xlsx grading")
    parser.add_argument("--task", choices=TASKS, help="Run one task")
    parser.add_argument("--all", action="store_true", help="Run all five tasks")
    parser.add_argument("--harness", choices=["hemogrid", "xlsx", "both"], default="both")
    parser.add_argument("--model", default=os.environ.get("FINMODEL_MODEL", ""))
    parser.add_argument("--api-base", default=os.environ.get("FINMODEL_API_BASE", DEFAULT_API_BASE))
    parser.add_argument("--api-key", default=os.environ.get("FINMODEL_API_KEY", ""))
    parser.add_argument("--max-turns", type=int, default=DEFAULT_MAX_TURNS)
    parser.add_argument("--runs", type=int, default=1)
    parser.add_argument("--out", default=None, help="Optional explicit run directory")
    args = parser.parse_args(argv)

    if args.self_test:
        return run_self_test()
    if args.grade_only:
        return run_grade_only(args.grade_only, recalc_com=args.recalc_com)

    if not args.task and not args.all:
        parser.error("provide --self-test, --grade-only DIR, or --task/--all for agent runs")
    if not args.api_key:
        print(
            json.dumps(
                {
                    "ok": False,
                    "error": "FINMODEL_API_KEY (or --api-key) is required for agent runs; use --self-test without an API key",
                },
                indent=2,
            ),
            file=sys.stderr,
        )
        return 2
    if not args.model:
        print(json.dumps({"ok": False, "error": "FINMODEL_MODEL (or --model) is required"}, indent=2), file=sys.stderr)
        return 2

    tasks = load_tasks()
    task_ids = TASKS if args.all else [args.task]
    harnesses = ["hemogrid", "xlsx"] if args.harness == "both" else [args.harness]
    run_root = args.out or os.path.join(RUNS_DIR, time.strftime("run_%Y%m%d_%H%M%S"))
    os.makedirs(run_root, exist_ok=True)

    all_results = []
    for run_idx in range(args.runs):
        for task_id in task_ids:
            for harness in harnesses:
                run_dir = os.path.join(run_root, f"{task_id}_{harness}" + (f"_r{run_idx + 1}" if args.runs > 1 else ""))
                res = run_agent_task(
                    tasks[task_id],
                    harness,
                    args.api_key,
                    args.api_base,
                    args.model,
                    args.max_turns,
                    run_dir,
                    recalc_com=args.recalc_com,
                )
                all_results.append(res)

    summary = {
        "ok": bool(all_results) and all(r["pass_at_1"] for r in all_results),
        "model": args.model,
        "runs": len(all_results),
        "passed": sum(1 for r in all_results if r["pass_at_1"]),
        "silent_failures": sum(1 for r in all_results if r["silent_failure"]),
        "results": [
            {k: r[k] for k in (
                "task",
                "harness",
                "pass_at_1",
                "turns",
                "prompt_tokens",
                "completion_tokens",
                "total_tokens",
                "wall_seconds",
                "silent_failure",
                "corruption_events",
            )}
            for r in all_results
        ],
    }
    with open(os.path.join(run_root, "results.json"), "w", encoding="utf-8", newline="\n") as f:
        json.dump(all_results, f, indent=2)
    print(json.dumps(summary, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
