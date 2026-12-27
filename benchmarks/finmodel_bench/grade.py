"""Automated grader for FinModel-Bench (Hemogrid .hemo CLI and .xlsx via openpyxl).

Usage:
    python grade.py --task T1 --harness hemogrid --file path.hemo
    python grade.py --task T1 --harness xlsx --file path.xlsx [--recalc-com]

Prints one JSON verdict with keys: ok, task, harness, checks_passed,
checks_total, silent_failure, formula_integrity_ok, numeric_ok,
sensitivity_ok, corruption_or_error, details.
"""

from __future__ import annotations

import argparse
import json
import math
import os
import shutil
import subprocess
import sys
import tempfile
import time

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
REPO_ROOT = os.path.dirname(os.path.dirname(SCRIPT_DIR))
if SCRIPT_DIR not in sys.path:
    sys.path.insert(0, SCRIPT_DIR)
import generate_seeds as gs  # noqa: E402

TOLERANCE = gs.TOLERANCE


# ---------------------------------------------------------------------------
# Hemogrid executable and subprocess helpers
# ---------------------------------------------------------------------------


def find_hemo_exe():
    candidates = []
    env = os.environ.get("HEMO_EXE")
    if env:
        candidates.append(env)
    candidates.extend(
        [
            os.path.join(REPO_ROOT, "hemo.exe"),
            os.path.join(REPO_ROOT, "hemo"),
            os.path.join(SCRIPT_DIR, "hemo.exe"),
            os.path.join(SCRIPT_DIR, "hemo"),
        ]
    )
    which = shutil.which("hemo.exe") or shutil.which("hemo")
    if which:
        candidates.append(which)
    for c in candidates:
        if c and os.path.isfile(c):
            return os.path.abspath(c)
    return None


def run_hemo(args, timeout=60, stdin_text=None):
    exe = find_hemo_exe()
    if not exe:
        raise RuntimeError("hemo executable not found (looked for hemo.exe/hemo near repo root)")
    return subprocess.run(
        [exe] + list(args),
        input=stdin_text,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=timeout,
    )


def parse_stdout_json(stdout):
    s = (stdout or "").strip()
    if not s:
        return None
    try:
        return json.loads(s)
    except Exception:
        pass
    for line in reversed(s.splitlines()):
        line = line.strip()
        if line.startswith("{"):
            try:
                return json.loads(line)
            except Exception:
                continue
    return None


def parse_stderr_diagnostics(stderr):
    s = (stderr or "").strip()
    if not s:
        return []
    for line in reversed(s.splitlines()):
        line = line.strip()
        if line.startswith("{"):
            try:
                env = json.loads(line)
                return env.get("diagnostics", []) or []
            except Exception:
                continue
    return []


# ---------------------------------------------------------------------------
# Address / range helpers for reading used cells
# ---------------------------------------------------------------------------


def rc_of(addr):
    return gs.addr_rc(addr)


def bbox_for_addrs(addrs, fallback="A1"):
    if not addrs:
        return fallback, fallback
    rcs = [rc_of(a) for a in addrs]
    rmin = min(r for r, _ in rcs)
    rmax = max(r for r, _ in rcs)
    cmin = min(c for _, c in rcs)
    cmax = max(c for _, c in rcs)
    return gs.range_addr(rmin, cmin, rmax, cmax), gs.range_addr(rmin, cmin, rmax, cmax)


def sheet_ranges(spec):
    by_sheet = {}
    for sheet in spec["sheets"]:
        by_sheet[sheet] = []
    for sheet, addr in spec["formula_cells"]:
        by_sheet.setdefault(sheet, []).append(addr)
    for sheet, addr, _exp in spec["numeric_cells"]:
        by_sheet.setdefault(sheet, []).append(addr)
    for sheet, addr, _prop, _exp in spec["styles"]:
        by_sheet.setdefault(sheet, []).append(addr)
    if spec.get("explain_cell"):
        sheet, addr = spec["explain_cell"]
        by_sheet.setdefault(sheet, []).append(addr)
    out = {}
    for sheet, addrs in by_sheet.items():
        rng, _ = bbox_for_addrs(addrs)
        out[sheet] = rng
    return out


def numeric_expected_map(task, overrides=None):
    exp = gs.expected_values(task, overrides)
    out = {}
    for sheet, cells in exp.items():
        for addr, val in cells.items():
            if isinstance(val, bool) or not isinstance(val, (int, float)):
                continue
            out[(sheet, addr)] = float(val)
    return out


def read_hemo_sheet(exe, file_path, sheet, rng):
    proc = subprocess.run(
        [exe, "read", file_path, "--range", rng, "--sheet", sheet],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=60,
    )
    if proc.returncode != 0:
        return None, proc
    env = parse_stdout_json(proc.stdout)
    if not env or not env.get("ok"):
        return None, proc
    cells = {}
    for c in (env.get("data") or {}).get("cells", []) or []:
        addr = str(c.get("addr", "")).upper()
        inp = c.get("input") or {}
        val = c.get("value") or {}
        cells[addr] = {
            "input_kind": inp.get("kind"),
            "input_value": inp.get("value"),
            "formula": inp.get("value") if inp.get("kind") == "formula" else None,
            "value_kind": val.get("kind"),
            "value": val.get("value"),
            "display": c.get("display"),
            "style": c.get("style") or {},
            "error": c.get("error"),
        }
    return cells, proc


def read_all_hemo_cells(exe, file_path, ranges):
    out = {}
    errors = []
    for sheet, rng in ranges.items():
        cells, proc = read_hemo_sheet(exe, file_path, sheet, rng)
        if cells is None:
            errors.append(
                {
                    "sheet": sheet,
                    "range": rng,
                    "exit": proc.returncode,
                    "stderr": (proc.stderr or "")[:400],
                }
            )
            out[sheet] = {}
        else:
            out[sheet] = cells
    return out, errors


# ---------------------------------------------------------------------------
# Check bookkeeping
# ---------------------------------------------------------------------------


class CheckSet:
    def __init__(self):
        self.items = []  # (category, name, ok, detail)
        self.formula = []
        self.numeric = []
        self.style = []
        self.sensitivity = []
        self.other = []

    def add(self, category, name, ok, detail=None):
        ok = bool(ok)
        entry = {"category": category, "name": name, "ok": ok}
        if detail is not None and not ok:
            entry["detail"] = detail
        self.items.append(entry)
        target = getattr(self, category if category in ("formula", "numeric", "style", "sensitivity") else "other")
        target.append(ok)
        return ok

    def passed(self):
        return sum(1 for x in self.items if x["ok"])

    def total(self):
        return len(self.items)

    def failures(self, limit=60):
        out = [x for x in self.items if not x["ok"]]
        return out[:limit]

    def category_ok(self, category):
        arr = getattr(self, category)
        return bool(arr) and all(arr)


def make_result(task_id, harness_name, file_path, checks, **extra):
    ok_all = checks.total() > 0 and checks.passed() == checks.total()
    formula_ok = checks.category_ok("formula")
    numeric_ok = checks.category_ok("numeric")
    sensitivity_ok = checks.category_ok("sensitivity")
    silent_failure = bool(extra.pop("silent_failure", False))
    corruption = bool(extra.pop("corruption_or_error", False))
    details = dict(extra)
    details["failures"] = checks.failures()
    details["failure_count"] = sum(1 for x in checks.items if not x["ok"])
    details["tolerance"] = TOLERANCE
    result = {
        "ok": bool(ok_all and not silent_failure and not corruption),
        "task": task_id,
        "harness": harness_name,
        "checks_passed": checks.passed(),
        "checks_total": checks.total(),
        "silent_failure": silent_failure,
        "formula_integrity_ok": formula_ok,
        "numeric_ok": numeric_ok,
        "sensitivity_ok": sensitivity_ok,
        "corruption_or_error": corruption,
        "details": details,
    }
    return result


# ---------------------------------------------------------------------------
# Hemogrid grader
# ---------------------------------------------------------------------------


def grade_hemogrid(task, file_path):
    checks = CheckSet()
    spec = gs.task_spec(task)
    exe = find_hemo_exe()
    details = {
        "task": task,
        "harness": "hemogrid",
        "file": os.path.abspath(file_path),
        "hemo_exe": exe,
    }
    if not exe:
        checks.add("other", "hemo_exe_found", False, "hemo.exe/hemo not found")
        return make_result(task, "hemogrid", file_path, checks, corruption_or_error=True, **details)
    if not os.path.isfile(file_path):
        checks.add("other", "file_exists", False, f"missing file: {file_path}")
        return make_result(task, "hemogrid", file_path, checks, corruption_or_error=True, **details)
    checks.add("other", "file_exists", True)

    ranges = sheet_ranges(spec)
    default_numeric = numeric_expected_map(task)
    after_numeric = numeric_expected_map(task, spec["sensitivity"]["overrides"])

    # 1. hemo check
    check_ok = False
    check_proc = None
    diagnostics = []
    try:
        check_proc = run_hemo(["check", file_path])
        env = parse_stdout_json(check_proc.stdout)
        diagnostics = parse_stderr_diagnostics(check_proc.stderr)
        data = (env or {}).get("data") or {}
        check_ok = (
            check_proc.returncode == 0
            and bool(env)
            and bool(env.get("ok"))
            and data.get("valid") is True
            and int(data.get("diagnostics", 0) or 0) == 0
            and len(diagnostics) == 0
        )
        details["check_exit"] = check_proc.returncode
        details["diagnostics"] = diagnostics[:10]
    except Exception as exc:
        details["check_error"] = f"{type(exc).__name__}: {exc}"
    checks.add("other", "hemo_check_clean", check_ok, details.get("diagnostics") or details.get("check_error"))

    # 2. Read all sheets
    read_cells, read_errors = read_all_hemo_cells(exe, file_path, ranges)
    details["read_errors"] = read_errors
    checks.add("other", "read_ok", len(read_errors) == 0, read_errors[:3])

    # 3. Scan for #REF! literals and error values
    ref_literals = []
    error_cells = []
    for sheet, cells in read_cells.items():
        for addr, c in cells.items():
            if c.get("input_kind") == "formula":
                src = str(c.get("formula") or "")
                if "#REF!" in src:
                    ref_literals.append(f"{sheet}!{addr}")
            if c.get("value_kind") == "error" or (c.get("error") not in (None, "")):
                error_cells.append(f"{sheet}!{addr}={c.get('error') or c.get('value')}")
    checks.add("other", "no_ref_literals", len(ref_literals) == 0, ref_literals[:10])
    checks.add("other", "no_error_values", len(error_cells) == 0, error_cells[:10])
    details["ref_literals"] = ref_literals[:10]
    details["error_cells"] = error_cells[:10]

    # 4. Formula integrity
    hardcoded_matches = 0
    formula_failures = []
    for sheet, addr in spec["formula_cells"]:
        c = read_cells.get(sheet, {}).get(addr)
        if c is None:
            formula_failures.append(f"{sheet}!{addr}:missing")
            checks.add("formula", f"formula:{sheet}!{addr}", False, "missing cell or unreadable sheet")
            continue
        src = c.get("formula")
        is_formula = c.get("input_kind") == "formula" and isinstance(src, str) and src.startswith("=")
        if is_formula:
            checks.add("formula", f"formula:{sheet}!{addr}", True)
        else:
            exp = default_numeric.get((sheet, addr))
            val = c.get("value")
            if exp is not None and c.get("value_kind") == "number" and isinstance(val, (int, float)):
                if abs(float(val) - exp) <= TOLERANCE:
                    hardcoded_matches += 1
            formula_failures.append(f"{sheet}!{addr}:{c.get('input_kind')}")
            checks.add(
                "formula",
                f"formula:{sheet}!{addr}",
                False,
                f"expected formula, found {c.get('input_kind')}={c.get('input_value')!r}",
            )
    details["formula_failures"] = formula_failures[:30]
    details["hardcoded_matches"] = hardcoded_matches

    # 5. Numeric checks
    numeric_failures = []
    for (sheet, addr), exp in sorted(default_numeric.items(), key=lambda kv: (kv[0][0], rc_of(kv[0][1]))):
        c = read_cells.get(sheet, {}).get(addr)
        if c is None:
            numeric_failures.append(f"{sheet}!{addr}:missing expected {exp}")
            checks.add("numeric", f"numeric:{sheet}!{addr}", False, "missing cell")
            continue
        val = c.get("value")
        got = c.get("value_kind")
        ok = got == "number" and isinstance(val, (int, float)) and abs(float(val) - exp) <= TOLERANCE
        if not ok:
            numeric_failures.append(f"{sheet}!{addr}: got {val!r} ({got}) expected {exp}")
        checks.add("numeric", f"numeric:{sheet}!{addr}", ok, f"got {val!r} ({got}) expected {exp}")
    details["numeric_failures"] = numeric_failures[:30]

    # 6. Styles (T1 formatting checks)
    for sheet, addr, prop, expected in spec["styles"]:
        c = read_cells.get(sheet, {}).get(addr)
        style = (c or {}).get("style") or {}
        got = style.get(prop)
        ok = got == expected
        checks.add("style", f"style:{sheet}!{addr}:{prop}", ok, f"got {got!r} expected {expected!r}")
    if spec["styles"]:
        style_failures = [x for x in checks.items if x["category"] == "style" and not x["ok"]]
        details["style_failures"] = [x["name"] + " " + str(x.get("detail", "")) for x in style_failures[:15]]

    # 7. Explain check (T5 EBITDA precedents)
    if spec.get("explain_cell"):
        sheet, addr = spec["explain_cell"]
        try:
            proc = run_hemo(["explain", file_path, addr, "--sheet", sheet])
            env = parse_stdout_json(proc.stdout) or {}
            data = env.get("data") or {}
            steps = data.get("steps") or []
            step_sheets = set()
            for st in steps:
                if isinstance(st, dict) and st.get("sheet"):
                    step_sheets.add(str(st.get("sheet")))
            ok = (
                proc.returncode == 0
                and bool(env.get("ok"))
                and data.get("error") is None
                and len(steps) > 0
                and "Assumptions" in step_sheets
                and "IncomeStatement" in step_sheets
            )
            checks.add(
                "other",
                "explain_ebitda_precedents",
                ok,
                f"exit={proc.returncode} error={data.get('error')} step_sheets={sorted(step_sheets)}",
            )
            details["explain_ok"] = ok
            details["explain_step_count"] = len(steps)
        except Exception as exc:
            checks.add("other", "explain_ebitda_precedents", False, f"{type(exc).__name__}: {exc}")

    # 8. Live sensitivity: mutate a temp copy, re-check and re-read
    mutations = spec["sensitivity"]["mutations"]
    overrides = spec["sensitivity"]["overrides"]
    try:
        with tempfile.TemporaryDirectory(prefix="finmodel_grade_") as td:
            tmp_path = os.path.join(td, "model.hemo")
            shutil.copyfile(file_path, tmp_path)
            commands = []
            for sheet, addr, value in mutations:
                commands.append(f"sheet {sheet}")
                commands.append(f"set {addr} {gs.format_number(value)}")
            stdin_text = "\n".join(commands) + "\n"
            details["sensitivity_mutations"] = [
                {"sheet": s, "addr": a, "value": v} for s, a, v in mutations
            ]
            mproc = run_hemo(["mutate", tmp_path, "--stdin"], stdin_text=stdin_text)
            menv = parse_stdout_json(mproc.stdout) or {}
            mutate_ok = mproc.returncode == 0 and bool(menv.get("ok"))
            checks.add(
                "sensitivity",
                "mutate_applied",
                mutate_ok,
                f"exit={mproc.returncode} stderr={(mproc.stderr or '')[:300]}",
            )
            if mutate_ok:
                cproc = run_hemo(["check", tmp_path])
                cenv = parse_stdout_json(cproc.stdout) or {}
                cdata = cenv.get("data") or {}
                cdiags = parse_stderr_diagnostics(cproc.stderr)
                post_check_ok = (
                    cproc.returncode == 0
                    and bool(cenv.get("ok"))
                    and cdata.get("valid") is True
                    and int(cdata.get("diagnostics", 0) or 0) == 0
                    and len(cdiags) == 0
                )
                checks.add("sensitivity", "post_mutation_check_clean", post_check_ok, cdiags[:3])

                post_cells, post_read_errors = read_all_hemo_cells(exe, tmp_path, ranges)
                checks.add("sensitivity", "post_mutation_read_ok", len(post_read_errors) == 0, post_read_errors[:2])

                post_errors = []
                for sh, cells in post_cells.items():
                    for ad, cc in cells.items():
                        if cc.get("value_kind") == "error" or (cc.get("error") not in (None, "")):
                            post_errors.append(f"{sh}!{ad}")
                checks.add("sensitivity", "post_mutation_no_errors", len(post_errors) == 0, post_errors[:8])

                sens_failures = []
                for (sheet, addr), exp in sorted(after_numeric.items(), key=lambda kv: (kv[0][0], rc_of(kv[0][1]))):
                    c = post_cells.get(sheet, {}).get(addr)
                    val = (c or {}).get("value")
                    got = (c or {}).get("value_kind")
                    ok = got == "number" and isinstance(val, (int, float)) and abs(float(val) - exp) <= TOLERANCE
                    if not ok:
                        sens_failures.append(f"{sheet}!{addr}: got {val!r} expected {exp}")
                    checks.add(
                        "sensitivity",
                        f"sens:{sheet}!{addr}",
                        ok,
                        f"got {val!r} ({got}) expected {exp}",
                    )
                details["sensitivity_numeric_failures"] = sens_failures[:30]

                # Post-mutation formula integrity (aggregate check)
                post_formula_bad = []
                for sheet, addr in spec["formula_cells"]:
                    c = post_cells.get(sheet, {}).get(addr) or {}
                    src = c.get("formula")
                    if not (c.get("input_kind") == "formula" and isinstance(src, str) and src.startswith("=")):
                        post_formula_bad.append(f"{sheet}!{addr}")
                checks.add(
                    "sensitivity",
                    "post_mutation_formulas_preserved",
                    len(post_formula_bad) == 0,
                    post_formula_bad[:8],
                )

                if spec.get("tie_out"):
                    tsheet, taddrs = spec["tie_out"]
                    bad = []
                    for taddr in taddrs:
                        c = post_cells.get(tsheet, {}).get(taddr) or {}
                        val = c.get("value")
                        if not (
                            c.get("value_kind") == "number"
                            and isinstance(val, (int, float))
                            and abs(float(val)) <= 1e-6
                        ):
                            bad.append(f"{tsheet}!{taddr}={val!r}")
                    checks.add(
                        "sensitivity",
                        "balance_sheet_tie_out_after_mutation",
                        len(bad) == 0,
                        bad[:8],
                    )
    except Exception as exc:
        checks.add("sensitivity", "sensitivity_exception", False, f"{type(exc).__name__}: {exc}")

    corruption = (
        (not check_ok)
        or bool(read_errors)
        or bool(ref_literals)
        or bool(error_cells)
    )
    silent = hardcoded_matches > 0
    details["sheets_found"] = {sheet: len(cells) for sheet, cells in read_cells.items()}
    return make_result(
        task,
        "hemogrid",
        file_path,
        checks,
        silent_failure=silent,
        corruption_or_error=corruption,
        **details,
    )


# ---------------------------------------------------------------------------
# XLSX grader (openpyxl + optional local COM recalculation)
# ---------------------------------------------------------------------------


def com_recalc_xlsx(path, timeout=90):
    """Recalculate an .xlsx in place via a local desktop COM automation instance."""
    if os.name != "nt":
        return False, "desktop COM recalculation is only available on Windows"
    script = (
        "$ErrorActionPreference='Stop';"
        "$p=$env:FINMODEL_RECALC_PATH;"
        "$assoc=(Get-ItemProperty -Path 'Registry::HKEY_LOCAL_MACHINE\\SOFTWARE\\Classes\\.xlsx' -ErrorAction SilentlyContinue).'(default)';"
        "if(-not $assoc){$assoc=(Get-ItemProperty -Path 'Registry::HKEY_CLASSES_ROOT\\.xlsx' -ErrorAction SilentlyContinue).'(default)'};"
        "if(-not $assoc){throw 'no .xlsx COM handler registered'};"
        "if($assoc -match '^([^.]+)\\.'){$appProgId=$Matches[1] + '.Application'}else{$appProgId=$assoc};"
        "$xl=New-Object -ComObject $appProgId;"
        "$xl.Visible=$false;"
        "$xl.DisplayAlerts=$false;"
        "try{"
        "$wb=$xl.Workbooks.Open($p,0,$false);"
        "$wb.Application.CalculateFullRebuild();"
        "$wb.Save();"
        "$wb.Close($false);"
        "}catch{"
        "[Console]::Error.WriteLine('RECALC_ERROR: ' + $_.Exception.Message);"
        "exit 1"
        "}finally{"
        "try{$xl.Quit()}catch{};"
        "try{[void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($xl)}catch{}"
        "}"
    )
    env = os.environ.copy()
    env["FINMODEL_RECALC_PATH"] = os.path.abspath(path)
    try:
        proc = subprocess.run(
            ["powershell", "-NoProfile", "-NonInteractive", "-Command", script],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=timeout,
            env=env,
        )
        if proc.returncode != 0:
            return False, f"exit={proc.returncode} {(proc.stderr or proc.stdout or '')[:400]}"
        return True, "ok"
    except Exception as exc:
        return False, f"{type(exc).__name__}: {exc}"


def _safe_float(v):
    if isinstance(v, bool):
        return None
    if isinstance(v, (int, float)):
        if isinstance(v, float) and (math.isnan(v) or math.isinf(v)):
            return None
        return float(v)
    return None


def _is_error_text(v):
    return isinstance(v, str) and v.startswith("#")


def grade_xlsx(task, file_path, recalc_com=False):
    checks = CheckSet()
    spec = gs.task_spec(task)
    details = {
        "task": task,
        "harness": "xlsx",
        "file": os.path.abspath(file_path),
        "recalc_com_requested": bool(recalc_com),
    }
    default_numeric = numeric_expected_map(task)
    after_numeric = numeric_expected_map(task, spec["sensitivity"]["overrides"])

    if not os.path.isfile(file_path):
        checks.add("other", "file_exists", False, f"missing file: {file_path}")
        return make_result(task, "xlsx", file_path, checks, corruption_or_error=True, **details)
    checks.add("other", "file_exists", True)

    try:
        from openpyxl import load_workbook
    except Exception as exc:
        checks.add("other", "openpyxl_available", False, str(exc))
        return make_result(task, "xlsx", file_path, checks, corruption_or_error=True, **details)

    tmpdir = tempfile.mkdtemp(prefix="finmodel_xlsx_")
    try:
        work_file = os.path.abspath(file_path)
        if recalc_com:
            recalc_copy = os.path.join(tmpdir, "recalc.xlsx")
            shutil.copyfile(file_path, recalc_copy)
            ok_recalc, recalc_detail = com_recalc_xlsx(recalc_copy)
            details["recalc_com_ok"] = ok_recalc
            details["recalc_com_detail"] = recalc_detail
            if ok_recalc:
                work_file = recalc_copy
            else:
                checks.add("other", "recalc_com_success", False, recalc_detail)
        try:
            wb_f = load_workbook(work_file, data_only=False)
            wb_v = load_workbook(work_file, data_only=True)
        except Exception as exc:
            checks.add("other", "xlsx_readable", False, f"{type(exc).__name__}: {exc}")
            return make_result(task, "xlsx", file_path, checks, corruption_or_error=True, **details)
        checks.add("other", "xlsx_readable", True)

        def find_sheet(wb, wanted):
            low = wanted.lower()
            for name in wb.sheetnames:
                if name.lower() == low:
                    return wb[name]
            return None

        ws_f = {}
        ws_v = {}
        missing_sheets = []
        for sheet in spec["sheets"]:
            sf = find_sheet(wb_f, sheet)
            sv = find_sheet(wb_v, sheet)
            if sf is None or sv is None:
                missing_sheets.append(sheet)
            else:
                ws_f[sheet] = sf
                ws_v[sheet] = sv
        sheet_ok = len(missing_sheets) == 0
        checks.add("other", "required_sheets_present", sheet_ok, missing_sheets)

        # Formula integrity
        hardcoded_matches = 0
        formula_failures = []
        if sheet_ok:
            for sheet, addr in spec["formula_cells"]:
                fval = ws_f[sheet][addr].value
                is_formula = isinstance(fval, str) and fval.startswith("=")
                if is_formula:
                    checks.add("formula", f"formula:{sheet}!{addr}", True)
                else:
                    exp = default_numeric.get((sheet, addr))
                    cached = ws_v[sheet][addr].value
                    cf = _safe_float(cached)
                    if exp is not None and cf is not None and abs(cf - exp) <= TOLERANCE:
                        hardcoded_matches += 1
                    formula_failures.append(f"{sheet}!{addr}:{type(fval).__name__}")
                    checks.add(
                        "formula",
                        f"formula:{sheet}!{addr}",
                        False,
                        f"expected formula string starting '=', found {fval!r}",
                    )
        details["formula_failures"] = formula_failures[:30]
        details["hardcoded_matches"] = hardcoded_matches

        # Numeric checks (cached values from data_only=True)
        numeric_failures = []
        cached_missing = []
        cached_mismatch = []
        error_values = []
        if sheet_ok:
            for (sheet, addr), exp in sorted(default_numeric.items(), key=lambda kv: (kv[0][0], rc_of(kv[0][1]))):
                v = ws_v[sheet][addr].value
                if v is None:
                    cached_missing.append(f"{sheet}!{addr}")
                    checks.add("numeric", f"numeric:{sheet}!{addr}", False, "cached value is None/missing")
                    numeric_failures.append(f"{sheet}!{addr}: cached None expected {exp}")
                    continue
                if _is_error_text(v):
                    error_values.append(f"{sheet}!{addr}={v}")
                    checks.add("numeric", f"numeric:{sheet}!{addr}", False, f"error value {v}")
                    numeric_failures.append(f"{sheet}!{addr}: error {v}")
                    continue
                fv = _safe_float(v)
                ok = fv is not None and abs(fv - exp) <= TOLERANCE
                if not ok:
                    numeric_failures.append(f"{sheet}!{addr}: got {v!r} expected {exp}")
                    if fv is not None:
                        fval = ws_f[sheet][addr].value
                        if isinstance(fval, str) and fval.startswith("="):
                            cached_mismatch.append(f"{sheet}!{addr}")
                checks.add(
                    "numeric",
                    f"numeric:{sheet}!{addr}",
                    ok,
                    f"cached value {v!r} expected {exp}",
                )
        details["numeric_failures"] = numeric_failures[:30]
        details["cached_missing_count"] = len(cached_missing)
        details["cached_missing_sample"] = cached_missing[:10]
        details["cached_mismatch_count"] = len(cached_mismatch)
        details["cached_mismatch_sample"] = cached_mismatch[:10]
        details["error_values"] = error_values[:10]

        # Styles (number format + bold for T1)
        def xlsx_style_ok(sheet, addr, prop, expected):
            ws = ws_f.get(sheet)
            if ws is None:
                return False, "missing sheet"
            cell = ws[addr]
            if prop == "num_fmt":
                fmt = str(cell.number_format or "")
                if expected == "currency":
                    ok = ("$" in fmt) or ("USD" in fmt.upper()) or ("CURRENCY" in fmt.upper())
                elif expected == "percent":
                    ok = "%" in fmt
                elif expected == "general":
                    ok = fmt == "General"
                else:
                    ok = fmt != "General"
                return ok, f"number_format={fmt!r}"
            if prop == "bold":
                ok = bool(cell.font and cell.font.bold)
                return ok, f"bold={ok}"
            return False, f"unsupported style prop {prop}"

        for sheet, addr, prop, expected in spec["styles"]:
            if not sheet_ok or sheet not in ws_f:
                checks.add("style", f"style:{sheet}!{addr}:{prop}", False, "missing sheet")
                continue
            ok, detail = xlsx_style_ok(sheet, addr, prop, expected)
            checks.add("style", f"style:{sheet}!{addr}:{prop}", ok, detail)

        # Sensitivity via mutation + COM recalculation
        mutations = spec["sensitivity"]["mutations"]
        overrides = spec["sensitivity"]["overrides"]
        if not recalc_com or not details.get("recalc_com_ok", False):
            checks.add(
                "sensitivity",
                "sensitivity_recalc_available",
                False,
                "live .xlsx sensitivity requires --recalc-com with a working desktop calc engine",
            )
        else:
            try:
                mut_path = os.path.join(tmpdir, "mutated.xlsx")
                wb_m = load_workbook(work_file, data_only=False)
                for sheet, addr, value in mutations:
                    ws = find_sheet(wb_m, sheet)
                    if ws is None:
                        raise RuntimeError(f"mutation sheet not found: {sheet}")
                    ws[addr] = value
                wb_m.save(mut_path)
                ok_recalc2, detail2 = com_recalc_xlsx(mut_path)
                details["sensitivity_recalc_ok"] = ok_recalc2
                details["sensitivity_recalc_detail"] = detail2
                checks.add("sensitivity", "mutate_applied", ok_recalc2, detail2)
                if ok_recalc2:
                    wb_v2 = load_workbook(mut_path, data_only=True)
                    wb_f2 = load_workbook(mut_path, data_only=False)
                    ws_v2 = {}
                    ws_f2 = {}
                    missing2 = []
                    for sheet in spec["sheets"]:
                        sv = find_sheet(wb_v2, sheet)
                        sf = find_sheet(wb_f2, sheet)
                        if sv is None or sf is None:
                            missing2.append(sheet)
                        else:
                            ws_v2[sheet] = sv
                            ws_f2[sheet] = sf
                    checks.add("sensitivity", "post_mutation_sheets", len(missing2) == 0, missing2)
                    post_errors = []
                    sens_failures = []
                    for (sheet, addr), exp in sorted(after_numeric.items(), key=lambda kv: (kv[0][0], rc_of(kv[0][1]))):
                        if sheet not in ws_v2:
                            ok = False
                            got = None
                        else:
                            v = ws_v2[sheet][addr].value
                            if _is_error_text(v):
                                post_errors.append(f"{sheet}!{addr}={v}")
                            fv = _safe_float(v)
                            got = fv
                            ok = fv is not None and abs(fv - exp) <= TOLERANCE
                        if not ok:
                            sens_failures.append(f"{sheet}!{addr}: got {got!r} expected {exp}")
                        checks.add(
                            "sensitivity",
                            f"sens:{sheet}!{addr}",
                            ok,
                            f"got {got!r} expected {exp}",
                        )
                    checks.add(
                        "sensitivity",
                        "post_mutation_no_errors",
                        len(post_errors) == 0,
                        post_errors[:8],
                    )
                    details["sensitivity_numeric_failures"] = sens_failures[:30]
                    if spec.get("tie_out"):
                        tsheet, taddrs = spec["tie_out"]
                        bad = []
                        for taddr in taddrs:
                            if tsheet not in ws_v2:
                                bad.append(f"{tsheet}!{taddr}:missing sheet")
                                continue
                            v = ws_v2[tsheet][taddr].value
                            fv = _safe_float(v)
                            if fv is None or abs(fv) > 1e-6:
                                bad.append(f"{tsheet}!{taddr}={v!r}")
                        checks.add(
                            "sensitivity",
                            "balance_sheet_tie_out_after_mutation",
                            len(bad) == 0,
                            bad[:8],
                        )
            except Exception as exc:
                checks.add("sensitivity", "sensitivity_exception", False, f"{type(exc).__name__}: {exc}")

        formula_ok = checks.category_ok("formula") and sheet_ok
        corruption = (not sheet_ok) or bool(error_values)
        stale_or_missing = len(cached_missing) > 0 or len(cached_mismatch) > 0
        silent = hardcoded_matches > 0 or stale_or_missing
        details["stale_or_missing_cached"] = stale_or_missing
        return make_result(
            task,
            "xlsx",
            file_path,
            checks,
            silent_failure=silent,
            corruption_or_error=corruption,
            **details,
        )
    finally:
        shutil.rmtree(tmpdir, ignore_errors=True)


# ---------------------------------------------------------------------------
# Public API + CLI
# ---------------------------------------------------------------------------


def grade_task(task, harness, file_path, recalc_com=False):
    task = task.upper()
    if task not in ("T1", "T2", "T3", "T4", "T5"):
        raise ValueError(f"unknown task {task}")
    if harness == "hemogrid":
        return grade_hemogrid(task, file_path)
    if harness == "xlsx":
        return grade_xlsx(task, file_path, recalc_com=recalc_com)
    raise ValueError(f"unknown harness {harness}")


def main(argv=None):
    parser = argparse.ArgumentParser(description="FinModel-Bench automated grader")
    parser.add_argument("--task", required=True, choices=["T1", "T2", "T3", "T4", "T5"])
    parser.add_argument("--harness", required=True, choices=["hemogrid", "xlsx"])
    parser.add_argument("--file", required=True)
    parser.add_argument("--recalc-com", action="store_true", help="Recalculate .xlsx via local desktop COM first")
    args = parser.parse_args(argv)
    try:
        result = grade_task(args.task, args.harness, args.file, recalc_com=args.recalc_com)
    except Exception as exc:
        result = {
            "ok": False,
            "task": args.task,
            "harness": args.harness,
            "checks_passed": 0,
            "checks_total": 0,
            "silent_failure": False,
            "formula_integrity_ok": False,
            "numeric_ok": False,
            "sensitivity_ok": False,
            "corruption_or_error": True,
            "details": {"exception": f"{type(exc).__name__}: {exc}"},
        }
    print(json.dumps(result, indent=2, sort_keys=False))
    return 0 if result.get("ok") else 1


if __name__ == "__main__":
    raise SystemExit(main())
