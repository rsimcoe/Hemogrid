#!/usr/bin/env python3
"""Cross-tool verification for Hemogrid's one-way .grid -> .xlsx export.

Stages:
  1. Native export performance (hemo.exe export-xlsx) and JSON payload.
  2. openpyxl structural, formula, cached-value and style audit.
  3. Live Windows Desktop COM full recalculation parity (unless --skip-com).
  4. Cleanup and PASS/FAIL summary table.

Usage:
    python examples/verify_xlsx_export.py [--grid PATH] [--skip-com]

Exit code 0 only when every executed check passes.
"""

import argparse
import csv
import datetime
import gc
import json
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

try:
    import openpyxl
    from openpyxl.utils import get_column_letter
except ImportError as exc:  # pragma: no cover - environment prerequisite
    print(f"ERROR: openpyxl is required: {exc}", file=sys.stderr)
    raise SystemExit(2)

try:
    import winreg
except ImportError:  # pragma: no cover - non-Windows host
    winreg = None

REPO_ROOT = Path(__file__).resolve().parent.parent
HEMO_EXE = REPO_ROOT / "hemo.exe"
DEFAULT_GRID = REPO_ROOT / "examples" / "acme_3statement_model.grid"

EXPECTED_SHEETS = ["Assumptions", "IncomeStatement", "BalanceSheet", "CashFlow", "DCF"]
EXPECTED_SHEETS_COUNT = 5
EXPECTED_CELLS = 645
EXPECTED_FORMULAS = 440
ERROR_VALUES = {"#REF!", "#NAME?", "#VALUE!", "#DIV/0!", "#NUM!", "#N/A"}
TOLERANCE = 1e-4
EXPECTED_NET_INCOME = [
    32756.0,
    40964.0,
    50851.6,
    59617.136,
    68510.73504,
    77206.2632448,
    85337.28956928,
]


class Report:
    def __init__(self):
        self.checks = []

    def check(self, stage, name, ok, detail=""):
        if ok is None:
            state = None
        else:
            state = bool(ok)
        self.checks.append({"stage": stage, "name": name, "state": state, "detail": detail})
        tag = "SKIP" if state is None else ("PASS" if state else "FAIL")
        suffix = f" - {detail}" if detail else ""
        print(f"  [{tag}] {name}{suffix}")
        return state

    def skip(self, stage, name, detail=""):
        return self.check(stage, name, None, detail)

    def stage_state(self, stage):
        states = [c["state"] for c in self.checks if c["stage"] == stage]
        if not states:
            return "FAIL"
        if any(s is False for s in states):
            return "FAIL"
        if all(s is None for s in states):
            return "SKIP"
        return "PASS"

    def last_state(self, name):
        matches = [c["state"] for c in self.checks if c["name"] == name]
        if not matches:
            return "FAIL"
        state = matches[-1]
        if state is None:
            return "SKIP"
        return "PASS" if state else "FAIL"

    def totals(self):
        passed = sum(1 for c in self.checks if c["state"] is True)
        failed = sum(1 for c in self.checks if c["state"] is False)
        skipped = sum(1 for c in self.checks if c["state"] is None)
        return {"passed": passed, "failed": failed, "skipped": skipped}


def is_number(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool)


def to_serial_number(value):
    """Convert openpyxl date/datetime values to 1900-system serial numbers."""
    if isinstance(value, datetime.datetime):
        dt = value
    elif isinstance(value, datetime.date):
        dt = datetime.datetime(value.year, value.month, value.day)
    else:
        return value
    epoch = datetime.datetime(1899, 12, 30)
    delta = dt - epoch
    return delta.days + (delta.seconds + delta.microseconds / 1000000.0) / 86400.0


def read_reg_default(root, subkey):
    if winreg is None:
        return ""
    try:
        with winreg.OpenKey(root, subkey) as key:
            value, _ = winreg.QueryValueEx(key, "")
        if value is None:
            return ""
        return str(value).strip()
    except OSError:
        return ""


def derive_com_prog_id():
    if winreg is None:
        return None
    assoc = read_reg_default(winreg.HKEY_LOCAL_MACHINE, r"SOFTWARE\Classes\.xlsx")
    if not assoc:
        assoc = read_reg_default(winreg.HKEY_CLASSES_ROOT, r".xlsx")
    if not assoc:
        return None
    match = re.match(r"^([^.]+)\.", assoc)
    base = (match.group(1) + ".Application") if match else assoc
    if not read_reg_default(winreg.HKEY_CLASSES_ROOT, base + r"\CLSID"):
        return None
    curver = read_reg_default(winreg.HKEY_CLASSES_ROOT, base + r"\CurVer")
    if curver and read_reg_default(winreg.HKEY_CLASSES_ROOT, curver + r"\CLSID"):
        return curver
    return base


def derive_com_image_name(prog_id):
    if winreg is None or not prog_id:
        return None
    clsid = read_reg_default(winreg.HKEY_CLASSES_ROOT, prog_id + r"\CLSID")
    if not clsid:
        return None
    local_server = read_reg_default(winreg.HKEY_CLASSES_ROOT, "CLSID\\" + clsid + r"\LocalServer32")
    if not local_server:
        return None
    raw = local_server.strip()
    if raw.startswith('"'):
        exe = raw[1:].split('"', 1)[0]
    else:
        match = re.match(r"(?i)^(.*?\.exe)(?:\s|$)", raw)
        exe = match.group(1) if match else raw.split()[0]
    image = os.path.basename(exe.strip())
    return image or None


def list_com_image_pids(image_name):
    if not image_name:
        return set()
    try:
        proc = subprocess.run(
            ["tasklist", "/FO", "CSV", "/NH"],
            capture_output=True,
            text=True,
            errors="replace",
        )
    except OSError:
        return set()
    target = image_name.lower()
    pids = set()
    for line in proc.stdout.splitlines():
        line = line.strip()
        if not line.startswith('"'):
            continue
        try:
            parts = next(csv.reader([line]))
        except (StopIteration, csv.Error):
            continue
        if len(parts) >= 2 and parts[0].lower() == target:
            try:
                pids.add(int(parts[1]))
            except ValueError:
                pass
    return pids


def run_native_export(hemo_exe, grid, out_xlsx):
    started = time.perf_counter()
    proc = subprocess.run(
        [str(hemo_exe), "export-xlsx", str(grid), str(out_xlsx)],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    elapsed_ms = (time.perf_counter() - started) * 1000.0
    payload = None
    if proc.stdout.strip():
        try:
            payload = json.loads(proc.stdout)
        except json.JSONDecodeError:
            payload = None
    return proc.returncode, payload, proc.stdout, proc.stderr, elapsed_ms


def stage_native_export(report, metrics, hemo_exe, grid, out_xlsx):
    stage = "1-native"
    rc, payload, stdout, stderr, elapsed_ms = run_native_export(hemo_exe, grid, out_xlsx)
    metrics["export_ms"] = elapsed_ms
    report.check(stage, "export-xlsx exit code == 0", rc == 0, f"exit={rc}")
    data = payload.get("data") if isinstance(payload, dict) else None
    envelope_ok = (
        isinstance(payload, dict)
        and payload.get("schema_version") == 1
        and payload.get("command") == "export-xlsx"
        and payload.get("ok") is True
        and isinstance(data, dict)
    )
    if envelope_ok:
        envelope_detail = "schema_version=1, ok=true, command=export-xlsx"
    else:
        envelope_detail = f"stdout={stdout.strip()[:160]!r} stderr={stderr.strip()[:160]!r}"
    report.check(stage, "stdout JSON envelope ok", envelope_ok, envelope_detail)
    if not isinstance(data, dict):
        data = {}
    sheets_val = data.get("sheets")
    cells_val = data.get("cells")
    formulas_val = data.get("formulas")
    metrics["export_sheets"] = sheets_val
    metrics["export_cells"] = cells_val
    metrics["export_formulas"] = formulas_val
    report.check(stage, f"sheets == {EXPECTED_SHEETS_COUNT}", sheets_val == EXPECTED_SHEETS_COUNT, f"sheets={sheets_val}")
    report.check(stage, f"cells == {EXPECTED_CELLS}", cells_val == EXPECTED_CELLS, f"cells={cells_val}")
    report.check(stage, f"formulas == {EXPECTED_FORMULAS}", formulas_val == EXPECTED_FORMULAS, f"formulas={formulas_val}")
    exists = out_xlsx.exists()
    size = out_xlsx.stat().st_size if exists else 0
    metrics["xlsx_bytes"] = size
    size_ok = exists and size > 0 and data.get("bytes") == size
    report.check(
        stage,
        ".xlsx written and byte count matches JSON",
        size_ok,
        f"{size} bytes ({size / 1024.0:.2f} KB)",
    )


def read_hemo_sheet_cells(hemo_exe, grid, sheet, max_row, max_col):
    rng = f"A1:{get_column_letter(max_col)}{max_row}"
    proc = subprocess.run(
        [str(hemo_exe), "read", str(grid), "--sheet", sheet, "--range", rng, "--compact"],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    if proc.returncode != 0:
        return None, f"exit={proc.returncode} stderr={proc.stderr.strip()[:160]}"
    try:
        payload = json.loads(proc.stdout)
    except json.JSONDecodeError as exc:
        return None, f"invalid JSON: {exc}"
    if not (isinstance(payload, dict) and payload.get("ok") is True and isinstance(payload.get("data"), dict)):
        return None, "JSON ok=false"
    cells = payload["data"].get("cells")
    if not isinstance(cells, list):
        return None, "missing data.cells"
    return {cell["addr"]: cell for cell in cells}, ""


def stage_openpyxl_audit(report, metrics, ctx, hemo_exe, grid, xlsx_path):
    stage = "2-openpyxl"
    wb_formulas = openpyxl.load_workbook(xlsx_path, data_only=False)
    wb_values = openpyxl.load_workbook(xlsx_path, data_only=True)
    try:
        names_ok = wb_formulas.sheetnames == EXPECTED_SHEETS and wb_values.sheetnames == EXPECTED_SHEETS
        report.check(stage, "sheet names match expected 5-sheet order", names_ok, ", ".join(wb_formulas.sheetnames))

        exported_formulas = []
        missing_cache = []
        for ws in wb_formulas.worksheets:
            ws_val = wb_values[ws.title]
            for row in ws.iter_rows():
                for cell in row:
                    if isinstance(cell.value, str) and cell.value.startswith("="):
                        exported_formulas.append((ws.title, cell.coordinate, cell.value))
                        if ws_val[cell.coordinate].value is None:
                            missing_cache.append(f"{ws.title}!{cell.coordinate}")
        formula_count = len(exported_formulas)
        cached_present = formula_count - len(missing_cache)
        metrics["formula_cells"] = formula_count
        metrics["cached_present"] = cached_present
        report.check(
            stage,
            f"formula cells == {EXPECTED_FORMULAS}",
            formula_count == EXPECTED_FORMULAS,
            f"formulas={formula_count}",
        )
        cache_detail = f"{cached_present}/{formula_count} cached"
        if missing_cache:
            cache_detail += f", missing={missing_cache[:5]}"
        report.check(
            stage,
            "zero missing cached values on formula cells",
            not missing_cache and cached_present == formula_count,
            cache_detail,
        )

        error_cells = []
        for ws_v, ws_f in zip(wb_values.worksheets, wb_formulas.worksheets):
            for row in ws_v.iter_rows():
                for cell in row:
                    value = cell.value
                    if cell.data_type == "e" or (isinstance(value, str) and value in ERROR_VALUES):
                        error_cells.append(f"{ws_v.title}!{cell.coordinate}={value}")
            for row in ws_f.iter_rows():
                for cell in row:
                    value = cell.value
                    if isinstance(value, str) and value in ERROR_VALUES:
                        error_cells.append(f"{ws_f.title}!{cell.coordinate}={value}")
        error_cells = sorted(set(error_cells))
        metrics["openpyxl_error_count"] = len(error_cells)
        report.check(
            stage,
            "zero error values across all 5 sheets",
            not error_cells,
            "0 error values across 5 sheets" if not error_cells else f"errors={error_cells[:8]}",
        )

        ws_bs = wb_values["BalanceSheet"]
        ws_dcf = wb_values["DCF"]
        ws_is = wb_values["IncomeStatement"]

        bs_vals = [ws_bs.cell(row=28, column=col).value for col in range(2, 9)]
        bs_zero_ok = len(bs_vals) == 7 and all(is_number(v) and abs(float(v)) < 1e-9 for v in bs_vals)
        report.check(stage, "BalanceSheet!B28:H28 cached values == 0.0", bs_zero_ok, f"values={bs_vals}")

        for addr, expected, tol in (("B21", 918309.11, 0.01), ("B24", 972073.11, 0.01), ("B26", 97.2073, 0.001)):
            value = ws_dcf[addr].value
            ok = is_number(value) and abs(float(value) - expected) < tol
            report.check(stage, f"DCF!{addr} cached value approx {expected}", ok, f"value={value}")

        net_income_vals = [ws_is.cell(row=24, column=col).value for col in range(2, 9)]
        net_ok = len(net_income_vals) == len(EXPECTED_NET_INCOME) and all(
            is_number(v) and abs(float(v) - exp) < TOLERANCE
            for v, exp in zip(net_income_vals, EXPECTED_NET_INCOME)
        )
        net_detail = [round(float(v), 4) if is_number(v) else v for v in net_income_vals]
        report.check(
            stage,
            "IncomeStatement!B24:H24 Net Income matches Hemogrid baseline",
            net_ok,
            f"values={net_detail}",
        )

        ws_is_f = wb_formulas["IncomeStatement"]
        ws_dcf_f = wb_formulas["DCF"]
        header_ok = all(
            ws_is_f.cell(row=1, column=col).alignment.horizontal == "centerContinuous" for col in range(1, 9)
        )
        report.check(
            stage,
            "IncomeStatement!A1:H1 alignment == centerContinuous",
            header_ok,
            "8/8 cells centerContinuous" if header_ok else "alignment mismatch",
        )

        merged_count = sum(len(ws.merged_cells.ranges) for ws in wb_formulas.worksheets)
        metrics["merged_count"] = merged_count
        report.check(stage, "zero merged cell ranges on all 5 sheets", merged_count == 0, f"merged ranges={merged_count}")

        cell_b24 = ws_is_f["B24"]
        cell_b26 = ws_dcf_f["B26"]
        cell_b9 = ws_is_f["B9"]
        cell_a12 = ws_is_f["A12"]
        total_border_ok = (
            cell_b24.border.bottom.style == "double"
            and cell_b24.border.top.style == "thin"
            and cell_b26.border.bottom.style == "double"
            and cell_b26.border.top.style == "thin"
        )
        report.check(
            stage,
            "IncomeStatement!B24 and DCF!B26 borders top=thin bottom=double",
            total_border_ok,
            f"B24={cell_b24.border.top.style}/{cell_b24.border.bottom.style}, "
            f"B26={cell_b26.border.top.style}/{cell_b26.border.bottom.style}",
        )
        subtotal_border_ok = cell_b9.border.top.style == "thin" and cell_b9.border.bottom.style == "thin"
        report.check(
            stage,
            "IncomeStatement!B9 borders top=thin bottom=thin",
            subtotal_border_ok,
            f"B9={cell_b9.border.top.style}/{cell_b9.border.bottom.style}",
        )
        indent_ok = cell_a12.alignment.indent == 1
        report.check(stage, "IncomeStatement!A12 alignment.indent == 1", indent_ok, f"indent={cell_a12.alignment.indent}")
        fmt_b6 = ws_is_f["B6"].number_format
        b6_ok = "$" in fmt_b6 and "(" in fmt_b6 and "-" in fmt_b6 and "#,##0" in fmt_b6
        report.check(
            stage,
            "IncomeStatement!B6 accounting number format ($, (, -)",
            b6_ok,
            f"format={fmt_b6!r}",
        )
        fmt_b5 = ws_is_f["B5"].number_format
        b5_ok = fmt_b5.strip().lower() == "mmm-yy"
        report.check(stage, "IncomeStatement!B5 date number format mmm-yy", b5_ok, f"format={fmt_b5!r}")
        style_results = [
            header_ok,
            merged_count == 0,
            total_border_ok,
            subtotal_border_ok,
            indent_ok,
            b6_ok,
            b5_ok,
        ]
        metrics["style_fail_count"] = sum(1 for ok in style_results if not ok)

        sheet_bounds = {}
        for ws in wb_formulas.worksheets:
            sheet_bounds[ws.title] = (ws.max_row, ws.max_column)
        ctx["sheet_bounds"] = sheet_bounds

        hemo_cells = {}
        read_failures = []
        for title in EXPECTED_SHEETS:
            max_row, max_col = sheet_bounds.get(title, (1, 1))
            cells, err = read_hemo_sheet_cells(hemo_exe, grid, title, max_row, max_col)
            if cells is None:
                read_failures.append(f"{title}: {err}")
                hemo_cells[title] = {}
            else:
                hemo_cells[title] = cells
        ctx["hemo_cells"] = hemo_cells
        hemo_total = sum(len(v) for v in hemo_cells.values())
        read_detail = f"cells={hemo_total}"
        if read_failures:
            read_detail += f", failures={read_failures}"
        report.check(
            stage,
            f"Hemogrid CLI source read succeeded ({EXPECTED_CELLS} cells)",
            not read_failures and hemo_total == EXPECTED_CELLS,
            read_detail,
        )

        div_rx = re.compile(r"(?<![A-Za-z0-9_])DIV\s*\(", re.IGNORECASE)
        xlookup_src_rx = re.compile(r"(?<![A-Za-z0-9_])XLOOKUP\s*\(", re.IGNORECASE)
        xlookup_raw_rx = re.compile(r"(?<!_xlfn\.)XLOOKUP\(", re.IGNORECASE)
        concat_src_rx = re.compile(r"(?<![A-Za-z0-9_])CONCAT\s*\(", re.IGNORECASE)
        concat_raw_rx = re.compile(r"(?<!_xlfn\.)CONCAT\(", re.IGNORECASE)

        def source_count(sheet_names, rx):
            count = 0
            for title in sheet_names:
                for cell in hemo_cells.get(title, {}).values():
                    formula = cell.get("formula")
                    if isinstance(formula, str) and rx.search(formula):
                        count += 1
            return count

        raw_div = [
            f"{sheet}!{addr}={formula}"
            for sheet, addr, formula in exported_formulas
            if div_rx.search(formula)
        ]
        report.check(
            stage,
            "no raw DIV( in exported formulas",
            not raw_div,
            f"raw DIV occurrences={len(raw_div)}" if raw_div else "0 raw DIV( across 440 formulas",
        )
        src_div = source_count(["IncomeStatement"], div_rx)
        div_iferror = [
            formula
            for sheet, addr, formula in exported_formulas
            if sheet == "IncomeStatement" and "IFERROR((" in formula and ")/(" in formula
        ]
        bad_div_shape = [
            formula for formula in div_iferror if not re.match(r"^=IFERROR\(\(.+\)/\(.+\),.+\)$", formula)
        ]
        div_ok = src_div > 0 and len(div_iferror) == src_div and not bad_div_shape
        metrics["div_source"] = src_div
        metrics["div_translated"] = len(div_iferror)
        div_detail = f"{len(div_iferror)}/{src_div} IFERROR, raw DIV( 0"
        if bad_div_shape:
            div_detail += f", bad_shape={bad_div_shape[:2]}"
        report.check(
            stage,
            "IncomeStatement DIV margins translated to =IFERROR((...)/(...),fb)",
            div_ok,
            div_detail,
        )

        src_xlookup = source_count(["DCF"], xlookup_src_rx)
        prefixed_dcf = [
            formula
            for sheet, addr, formula in exported_formulas
            if sheet == "DCF" and "_xlfn.XLOOKUP(" in formula
        ]
        raw_xlookup = [
            f"{sheet}!{addr}"
            for sheet, addr, formula in exported_formulas
            if xlookup_raw_rx.search(formula)
        ]
        xlookup_ok = src_xlookup > 0 and len(prefixed_dcf) == src_xlookup and not raw_xlookup
        metrics["xlookup_source"] = src_xlookup
        metrics["xlookup_prefixed"] = len(prefixed_dcf)
        report.check(
            stage,
            "DCF XLOOKUP formulas exported with _xlfn.XLOOKUP(",
            xlookup_ok,
            f"{len(prefixed_dcf)}/{src_xlookup} prefixed, raw unprefixed={len(raw_xlookup)}",
        )

        src_concat = source_count(EXPECTED_SHEETS, concat_src_rx)
        prefixed_concat = [
            formula for sheet, addr, formula in exported_formulas if "_xlfn.CONCAT(" in formula
        ]
        raw_concat = [
            f"{sheet}!{addr}"
            for sheet, addr, formula in exported_formulas
            if concat_raw_rx.search(formula)
        ]
        concat_ok = not raw_concat and (src_concat == 0 or len(prefixed_concat) == src_concat)
        report.check(
            stage,
            "CONCAT translation check (0 unprefixed occurrences)",
            concat_ok,
            f"source={src_concat}, prefixed={len(prefixed_concat)}, raw={len(raw_concat)}",
        )
    finally:
        wb_formulas.close()
        wb_values.close()


def desktop_com_recalc(prog_id, src_xlsx, dst_xlsx, image_name, baseline_pids):
    import pythoncom
    import win32com.client

    outcome = {
        "opened": False,
        "sheet_count": 0,
        "calc_state": None,
        "recalc_ms": 0.0,
        "saved": False,
        "error": None,
        "spawned_pids": [],
    }
    pythoncom.CoInitialize()
    app = None
    wb = None
    try:
        try:
            app = win32com.client.DispatchEx(prog_id)
            spawned = list_com_image_pids(image_name) - baseline_pids
            app.Visible = False
            app.DisplayAlerts = False
            app.ScreenUpdating = False
            app.EnableEvents = False
            wb = app.Workbooks.Open(str(src_xlsx), UpdateLinks=0, ReadOnly=False)
            outcome["opened"] = True
            outcome["sheet_count"] = int(wb.Worksheets.Count)
            spawned |= list_com_image_pids(image_name) - baseline_pids
            try:
                app.Calculation = -4105
            except Exception:
                pass
            started = time.perf_counter()
            app.CalculateFullRebuild()
            outcome["recalc_ms"] = (time.perf_counter() - started) * 1000.0
            try:
                outcome["calc_state"] = int(app.CalculationState)
            except Exception:
                outcome["calc_state"] = None
            wb.SaveAs(str(dst_xlsx), FileFormat=51)
            outcome["saved"] = Path(dst_xlsx).exists()
            wb.Close(SaveChanges=False)
            wb = None
            app.Quit()
            app = None
            outcome["spawned_pids"] = sorted(spawned)
        except Exception as exc:
            outcome["error"] = f"{type(exc).__name__}: {exc}"
    finally:
        if wb is not None:
            try:
                wb.Close(SaveChanges=False)
            except Exception:
                pass
        if app is not None:
            try:
                app.Quit()
            except Exception:
                pass
        wb = None
        app = None
        gc.collect()
        pythoncom.CoUninitialize()
    return outcome


def subset_parity(hemo_map, com_map, addresses):
    ok_count = 0
    max_diff = 0.0
    for addr in addresses:
        hv = hemo_map.get(addr)
        cv = com_map.get(addr)
        if is_number(hv) and is_number(cv):
            diff = abs(float(cv) - float(hv))
            if math.isfinite(diff):
                if diff > max_diff:
                    max_diff = diff
                if diff < TOLERANCE:
                    ok_count += 1
    return ok_count, max_diff


def compare_com_values(report, metrics, ctx, com_by_sheet):
    stage = "3-desktop-com"
    hemo_cells = ctx.get("hemo_cells", {})
    hemo_by_sheet = {
        title: {addr: cell.get("value") for addr, cell in cells.items()}
        for title, cells in hemo_cells.items()
    }
    hemo_total = sum(len(v) for v in hemo_by_sheet.values())
    com_total = sum(len(v) for v in com_by_sheet.values())
    missing = []
    extra = []
    for title in EXPECTED_SHEETS:
        hv = hemo_by_sheet.get(title, {})
        cv = com_by_sheet.get(title, {})
        for addr in hv:
            if addr not in cv:
                missing.append(f"{title}!{addr}")
        for addr in cv:
            if addr not in hv:
                extra.append(f"{title}!{addr}")
    cells_match_ok = hemo_total == EXPECTED_CELLS and com_total == EXPECTED_CELLS and not missing and not extra
    report.check(
        stage,
        f"populated cells match between Hemogrid and Desktop COM ({EXPECTED_CELLS})",
        cells_match_ok,
        f"hemo={hemo_total}, com={com_total}, missing={len(missing)}, extra={len(extra)}",
    )

    expected_numeric = sum(
        1
        for title in EXPECTED_SHEETS
        for value in hemo_by_sheet.get(title, {}).values()
        if is_number(value)
    )
    numeric_count = 0
    nonnumeric_count = 0
    max_diff = 0.0
    numeric_failures = []
    type_failures = []
    text_failures = []
    for title in EXPECTED_SHEETS:
        hv_map = hemo_by_sheet.get(title, {})
        cv_map = com_by_sheet.get(title, {})
        for addr, hv in hv_map.items():
            if addr not in cv_map:
                continue
            cv = cv_map[addr]
            if is_number(hv):
                if not is_number(cv):
                    type_failures.append(f"{title}!{addr} hemo={hv!r} com={cv!r}")
                    continue
                numeric_count += 1
                diff = abs(float(cv) - float(hv))
                if math.isfinite(diff) and diff > max_diff:
                    max_diff = diff
                if not math.isfinite(diff) or diff >= TOLERANCE:
                    numeric_failures.append(f"{title}!{addr} hemo={hv!r} com={cv!r} diff={diff:.3e}")
            else:
                nonnumeric_count += 1
                if isinstance(hv, bool) or isinstance(cv, bool):
                    if not (isinstance(hv, bool) and isinstance(cv, bool) and hv == cv):
                        type_failures.append(f"{title}!{addr} hemo={hv!r} com={cv!r}")
                elif isinstance(hv, str):
                    if not (isinstance(cv, str) and cv == hv):
                        text_failures.append(f"{title}!{addr} hemo={hv!r} com={cv!r}")
                elif hv != cv:
                    text_failures.append(f"{title}!{addr} hemo={hv!r} com={cv!r}")
    metrics["max_numeric_diff"] = max_diff
    metrics["com_numeric_compared"] = numeric_count
    metrics["com_cells_compared"] = numeric_count + nonnumeric_count
    numeric_ok = numeric_count == expected_numeric and numeric_count > 0 and not numeric_failures and not type_failures
    numeric_detail = f"numeric={numeric_count}/{expected_numeric}, max_diff={max_diff:.3e}"
    if numeric_failures:
        numeric_detail += f", failures={numeric_failures[:4]}"
    if type_failures:
        numeric_detail += f", type_failures={type_failures[:4]}"
    report.check(
        stage,
        f"numeric parity across {numeric_count} numeric cells (< {TOLERANCE:g} tolerance)",
        numeric_ok,
        numeric_detail,
    )
    expected_nonnumeric = EXPECTED_CELLS - expected_numeric
    text_ok = nonnumeric_count == expected_nonnumeric and not type_failures and not text_failures
    text_detail = f"non_numeric={nonnumeric_count}/{expected_nonnumeric}"
    mismatches = (type_failures + text_failures)[:4]
    if mismatches:
        text_detail += f", mismatches={mismatches}"
    report.check(
        stage,
        f"text and boolean parity across {nonnumeric_count} non-numeric cells",
        text_ok,
        text_detail,
    )

    def cell_value(title, addr):
        return com_by_sheet.get(title, {}).get(addr)

    bs_check_addrs = [f"{get_column_letter(col)}28" for col in range(2, 9)]
    bs_vals = [cell_value("BalanceSheet", addr) for addr in bs_check_addrs]
    bs_ok = len(bs_vals) == 7 and all(is_number(v) and abs(float(v)) < 1e-9 for v in bs_vals)
    report.check(stage, "BalanceSheet!B28:H28 == 0 after Desktop COM recalc", bs_ok, f"values={bs_vals}")

    bridge_specs = (("B21", 918309.11, 0.01), ("B24", 972073.11, 0.01), ("B26", 97.2073, 0.001))
    bridge_ok = True
    bridge_parts = []
    for addr, expected, tol in bridge_specs:
        cv = cell_value("DCF", addr)
        hv = hemo_by_sheet.get("DCF", {}).get(addr)
        ok = (
            is_number(cv)
            and is_number(hv)
            and abs(float(cv) - float(hv)) < TOLERANCE
            and abs(float(cv) - expected) < tol
        )
        bridge_ok = bridge_ok and ok
        bridge_parts.append(f"{addr}={float(cv):.4f}" if is_number(cv) else f"{addr}={cv!r}")
    report.check(
        stage,
        "DCF valuation bridge parity (B21 EV, B24 equity, B26 share price)",
        bridge_ok,
        ", ".join(bridge_parts),
    )

    sens_addrs = [f"{get_column_letter(col)}{row}" for row in range(30, 35) for col in range(3, 8)]
    sens_ok_count, sens_max = subset_parity(
        hemo_by_sheet.get("DCF", {}), com_by_sheet.get("DCF", {}), sens_addrs
    )
    metrics["sensitivity_ok"] = sens_ok_count
    report.check(
        stage,
        "DCF 5x5 sensitivity grid parity (C30:G34, 25 cells)",
        sens_ok_count == 25,
        f"{sens_ok_count}/25 numeric, max_diff={sens_max:.3e}",
    )

    kpi_addrs = ["C38", "D38", "E38", "F38", "G38", "B41"]
    kpi_ok_count, kpi_max = subset_parity(
        hemo_by_sheet.get("DCF", {}), com_by_sheet.get("DCF", {}), kpi_addrs
    )
    metrics["xlookup_kpi_ok"] = kpi_ok_count
    report.check(
        stage,
        "DCF XLOOKUP KPI parity (C38:G38, B41 = 6 cells)",
        kpi_ok_count == 6,
        f"{kpi_ok_count}/6 numeric, max_diff={kpi_max:.3e}",
    )


def stage_desktop_com(report, metrics, ctx, hemo_exe, grid, xlsx_path, recalc_path):
    stage = "3-desktop-com"
    prog_id = derive_com_prog_id()
    image_name = derive_com_image_name(prog_id) if prog_id else None
    metrics["com_prog_id"] = prog_id or ""
    metrics["com_image_name"] = image_name or ""
    resolved_ok = bool(prog_id and image_name)
    report.check(
        stage,
        "registry-derived Desktop COM ProgID resolved",
        resolved_ok,
        f"progid={prog_id}, host={image_name}",
    )
    if not resolved_ok:
        return

    baseline = list_com_image_pids(image_name)
    metrics["com_baseline"] = len(baseline)
    try:
        outcome = desktop_com_recalc(prog_id, xlsx_path, recalc_path, image_name, baseline)
    except ImportError as exc:
        report.check(stage, "Desktop COM Python bridge available", False, f"{type(exc).__name__}: {exc}")
        return
    except Exception as exc:
        report.check(stage, "Desktop COM recalculation ran", False, f"{type(exc).__name__}: {exc}")
        outcome = None

    spawned_pids = set(outcome["spawned_pids"]) if outcome else set()
    metrics["com_spawned"] = len(spawned_pids)
    gc.collect()
    deadline = time.monotonic() + 15.0
    remaining = set()
    while True:
        current = list_com_image_pids(image_name)
        remaining = current - baseline
        if not remaining or time.monotonic() >= deadline:
            break
        time.sleep(0.2)
    metrics["orphan_com_processes"] = len(remaining)
    orphan_detail = (
        f"spawned={len(spawned_pids)}, baseline={len(baseline)}, remaining={sorted(remaining)}"
    )

    if outcome is None:
        report.check(stage, "Orphan Desktop COM processes == 0", len(remaining) == 0, orphan_detail)
        return

    try:
        opened_ok = (
            outcome["error"] is None
            and outcome["opened"]
            and outcome["sheet_count"] == EXPECTED_SHEETS_COUNT
        )
        report.check(
            stage,
            "Desktop COM launched isolated instance and opened .xlsx",
            opened_ok,
            outcome["error"] or f"sheets={outcome['sheet_count']}",
        )
        calc_ok = outcome["error"] is None and outcome["calc_state"] == 0
        report.check(
            stage,
            "CalculateFullRebuild completed (state 0 = done)",
            calc_ok,
            f"state={outcome['calc_state']}, recalc_ms={outcome['recalc_ms']:.1f}",
        )
        metrics["com_recalc_ms"] = outcome["recalc_ms"]
        saved_size = recalc_path.stat().st_size if recalc_path.exists() else 0
        report.check(
            stage,
            "recalculated .xlsx saved",
            outcome["saved"] and saved_size > 0,
            f"{saved_size} bytes",
        )
        if recalc_path.exists() and saved_size > 0:
            wb_recalc_values = openpyxl.load_workbook(recalc_path, data_only=True)
            wb_recalc_formulas = openpyxl.load_workbook(recalc_path, data_only=False)
            try:
                names_ok = wb_recalc_values.sheetnames == EXPECTED_SHEETS
                report.check(
                    stage,
                    "recalculated workbook sheet names match",
                    names_ok,
                    ", ".join(wb_recalc_values.sheetnames),
                )
                recalc_formulas = 0
                for ws in wb_recalc_formulas.worksheets:
                    for row in ws.iter_rows():
                        for cell in row:
                            if isinstance(cell.value, str) and cell.value.startswith("="):
                                recalc_formulas += 1
                report.check(
                    stage,
                    f"recalculated workbook preserves {EXPECTED_FORMULAS} formulas",
                    recalc_formulas == EXPECTED_FORMULAS,
                    f"formulas={recalc_formulas}",
                )
                com_errors = []
                com_by_sheet = {}
                for ws in wb_recalc_values.worksheets:
                    sheet_vals = {}
                    for row in ws.iter_rows():
                        for cell in row:
                            value = cell.value
                            if value is None:
                                continue
                            if cell.data_type == "e" or (isinstance(value, str) and value in ERROR_VALUES):
                                com_errors.append(f"{ws.title}!{cell.coordinate}={value}")
                            sheet_vals[cell.coordinate] = to_serial_number(value)
                    com_by_sheet[ws.title] = sheet_vals
                unique_errors = sorted(set(com_errors))
                metrics["com_error_count"] = len(unique_errors)
                report.check(
                    stage,
                    "zero formula errors across all 5 sheets after COM recalc",
                    not unique_errors,
                    "0 error values across 5 sheets" if not unique_errors else f"errors={unique_errors[:8]}",
                )
                compare_com_values(report, metrics, ctx, com_by_sheet)
            finally:
                wb_recalc_values.close()
                wb_recalc_formulas.close()
    except Exception as exc:
        report.check(stage, "recalculated workbook audit completed", False, f"{type(exc).__name__}: {exc}")
    report.check(stage, "Orphan Desktop COM processes == 0", len(remaining) == 0, orphan_detail)


def print_summary(report, metrics, skip_com):
    totals = report.totals()
    passed, failed, skipped = totals["passed"], totals["failed"], totals["skipped"]
    overall = "PASS" if failed == 0 else "FAIL"
    s1 = report.stage_state("1-native")
    s2 = report.stage_state("2-openpyxl")

    def mval(key):
        value = metrics.get(key)
        return "?" if value is None else value

    size_bytes = metrics.get("xlsx_bytes", 0) or 0
    export_ms = metrics.get("export_ms", 0.0) or 0.0
    style_fail = metrics.get("style_fail_count")
    if style_fail == 0:
        style_detail = "centerContinuous, borders, indent 1, accounting, mmm-yy OK"
    elif style_fail is None:
        style_detail = "?"
    else:
        style_detail = f"{style_fail} style checks failed"

    rows = [
        ("Native export wall time", f"{export_ms:.1f} ms", s1),
        (".xlsx file size", f"{size_bytes / 1024.0:.2f} KB ({size_bytes} bytes)", s1),
        (
            "Sheets / cells / formulas",
            f"{mval('export_sheets')} / {mval('export_cells')} / {mval('export_formulas')}",
            s1,
        ),
        ("openpyxl cached formula values", f"{mval('cached_present')} / {mval('formula_cells')}", s2),
        (
            "openpyxl error values / merged cells",
            f"{mval('openpyxl_error_count')} / {mval('merged_count')}",
            s2,
        ),
        (
            "OOXML formula translations",
            f"{mval('div_translated')}/{mval('div_source')} DIV->IFERROR, "
            f"{mval('xlookup_prefixed')}/{mval('xlookup_source')} _xlfn.XLOOKUP",
            s2,
        ),
        ("SEC & Wall Street styles", style_detail, s2),
    ]

    if skip_com:
        rows.extend(
            [
                ("Desktop COM recalculation", "skipped (--skip-com)", "SKIP"),
                ("Cells compared (Hemogrid vs Desktop COM)", "skipped (--skip-com)", "SKIP"),
                ("Max numeric diff (Hemogrid vs Desktop COM)", "skipped (--skip-com)", "SKIP"),
                ("Sensitivity grid / XLOOKUP KPIs", "skipped (--skip-com)", "SKIP"),
                ("Orphan Desktop COM processes", "skipped (--skip-com)", "SKIP"),
            ]
        )
    else:
        s3 = report.stage_state("3-desktop-com")
        max_diff = metrics.get("max_numeric_diff", 0.0) or 0.0
        orphan_state = report.last_state("Orphan Desktop COM processes == 0")
        orphan_detail = (
            f"{mval('orphan_com_processes')} remaining "
            f"(spawned {mval('com_spawned')}, baseline {mval('com_baseline')})"
        )
        rows.extend(
            [
                ("Desktop COM recalculation errors", str(mval("com_error_count")), s3),
                (
                    "Cells compared (Hemogrid vs Desktop COM)",
                    f"{mval('com_cells_compared')} ({mval('com_numeric_compared')} numeric)",
                    s3,
                ),
                (
                    "Max numeric diff (Hemogrid vs Desktop COM)",
                    f"{max_diff:.6f} ({max_diff:.3e})",
                    s3,
                ),
                (
                    "Sensitivity grid / XLOOKUP KPIs",
                    f"{mval('sensitivity_ok')}/25 / {mval('xlookup_kpi_ok')}/6",
                    s3,
                ),
                ("Orphan Desktop COM processes", orphan_detail, orphan_state),
            ]
        )

    if failed == 0:
        if skipped == 0:
            overall_detail = f"100% PASS ({passed}/{passed + failed} checks)"
        else:
            overall_detail = f"PASS ({passed}/{passed + failed} executed checks; {skipped} skipped)"
    else:
        overall_detail = f"FAIL ({failed} failed, {passed} passed, {skipped} skipped)"
    rows.append(("Checks", f"{passed} passed, {failed} failed, {skipped} skipped", overall))
    rows.append(("Overall", overall_detail, overall))

    headers = ("Metric", "Value", "Result")
    widths = [
        max(len(headers[i]), max(len(str(row[i])) for row in rows))
        for i in range(3)
    ]
    separator = "+" + "+".join("-" * (width + 2) for width in widths) + "+"

    def format_row(row):
        return "| " + " | ".join(str(row[i]).ljust(widths[i]) for i in range(3)) + " |"

    print("\n" + "=" * len(separator))
    print(" CROSS-TOOL .XLSX EXPORT VERIFICATION SUMMARY")
    print("=" * len(separator))
    print(separator)
    print(format_row(headers))
    print(separator)
    for row in rows:
        print(format_row(row))
    print(separator)


def run_verification(args, grid_path, report, metrics, ctx, work_dir):
    temp_xlsx = work_dir / "acme_model_export.xlsx"
    recalc_xlsx = work_dir / "acme_model_recalc.xlsx"

    print("\n[1/4] Native export performance")
    try:
        stage_native_export(report, metrics, HEMO_EXE, grid_path, temp_xlsx)
    except Exception as exc:
        report.check("1-native", "stage completed without exception", False, f"{type(exc).__name__}: {exc}")

    print("\n[2/4] openpyxl structural, formula, cache & style audit")
    if temp_xlsx.exists():
        try:
            stage_openpyxl_audit(report, metrics, ctx, HEMO_EXE, grid_path, temp_xlsx)
        except Exception as exc:
            report.check("2-openpyxl", "stage completed without exception", False, f"{type(exc).__name__}: {exc}")
    else:
        report.check("2-openpyxl", "exported .xlsx available for audit", False, "missing temp .xlsx from stage 1")

    print("\n[3/4] Live Windows Desktop COM recalculation parity")
    if args.skip_com:
        report.skip("3-desktop-com", "Desktop COM recalculation parity", "skipped via --skip-com")
    elif temp_xlsx.exists() and "sheet_bounds" in ctx:
        try:
            stage_desktop_com(report, metrics, ctx, HEMO_EXE, grid_path, temp_xlsx, recalc_xlsx)
        except Exception as exc:
            report.check("3-desktop-com", "stage completed without exception", False, f"{type(exc).__name__}: {exc}")
    else:
        report.check("3-desktop-com", "Desktop COM recalculation parity", False, "prerequisite stages failed")


def parse_args():
    parser = argparse.ArgumentParser(
        description=(
            "Verify Hemogrid's one-way .xlsx export with openpyxl and the "
            "Windows Desktop COM spreadsheet engine."
        )
    )
    parser.add_argument(
        "--grid",
        default=None,
        help="Path to the .grid workbook (default: examples/acme_3statement_model.grid)",
    )
    parser.add_argument(
        "--skip-com",
        action="store_true",
        help="Skip the Desktop COM recalculation parity stage",
    )
    return parser.parse_args()


def main():
    args = parse_args()
    hemo_exe = REPO_ROOT / "hemo.exe"
    grid_path = Path(args.grid).expanduser().resolve() if args.grid else DEFAULT_GRID
    if not hemo_exe.exists():
        print(f"ERROR: hemo.exe not found at {hemo_exe}", file=sys.stderr)
        return 2
    if not grid_path.exists():
        print(f"ERROR: grid workbook not found: {grid_path}", file=sys.stderr)
        return 2

    print("Hemogrid .xlsx export cross-tool verification")
    print(f"  grid: {grid_path}")
    print(f"  hemo: {hemo_exe}")

    report = Report()
    metrics = {}
    ctx = {}
    temp_dir = None
    try:
        temp_dir = Path(tempfile.mkdtemp(prefix="hemogrid_xlsx_verify_"))
        try:
            run_verification(args, grid_path, report, metrics, ctx, temp_dir)
        except Exception as exc:
            report.check("verification", "verification harness completed", False, f"{type(exc).__name__}: {exc}")
    finally:
        if temp_dir is not None:
            shutil.rmtree(temp_dir, ignore_errors=True)

    print("\n[4/4] Cleanup & summary")
    cleaned = temp_dir is not None and not temp_dir.exists()
    report.check(
        "4-cleanup",
        "Temporary .xlsx artifacts cleaned up",
        cleaned,
        f"removed {temp_dir}" if cleaned else f"leftover {temp_dir}",
    )
    print_summary(report, metrics, args.skip_com)
    totals = report.totals()
    return 0 if totals["failed"] == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
