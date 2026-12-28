#!/usr/bin/env python3
"""Generate exact .xlsx equivalents of the Hemogrid benchmark workbooks W1-W4.

Mirrors benchmarks/generate_workbooks.ps1 cell-for-cell (same sheets, cells,
formulas, number formats and column widths) and emits metadata used by the
head-to-head comparison report:

  - compressed .xlsx size and unzipped XML payload size
  - canonical .grid size (raw + gzipped, after `hemo format` coalescing)
  - LLM token footprint estimates (chars / 4) for .grid, unzipped .xlsx XML and
    `hemo read --compact` on a 50-row slice
  - 1-cell git diff cleanliness (.grid text diff vs .xlsx binary/unzipped XML)

openpyxl cannot calculate formulas, so .xlsx files store formula strings with
no cached values. That limitation is intentional and reported honestly.

Usage:
    python benchmarks/generate_xlsx_workbooks.py
"""

from __future__ import annotations

import datetime
import difflib
import gzip
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
REPO_ROOT = os.path.dirname(SCRIPT_DIR)
WORKBOOKS_DIR = os.path.join(SCRIPT_DIR, "workbooks")
RESULTS_DIR = os.path.join(SCRIPT_DIR, "results")
METADATA_JSON = os.path.join(RESULTS_DIR, "p17b_xlsx_metadata.json")


def find_hemo_exe():
    env = os.environ.get("HEMO_EXE")
    candidates = []
    if env:
        candidates.append(env)
    candidates.extend(
        [
            os.path.join(REPO_ROOT, "hemo.exe"),
            os.path.join(REPO_ROOT, "hemo"),
        ]
    )
    which = shutil.which("hemo.exe") or shutil.which("hemo")
    if which:
        candidates.append(which)
    for c in candidates:
        if c and os.path.isfile(c):
            return os.path.abspath(c)
    raise RuntimeError("hemo executable not found (build it with scripts/build-windows.ps1 -Release)")


# ---------------------------------------------------------------------------
# A1 / address helpers
# ---------------------------------------------------------------------------


def col_letters(index: int) -> str:
    """0-based column index -> letters (0 -> A, 25 -> Z, 26 -> AA)."""
    n = index
    out = ""
    while True:
        rem = n % 26
        out = chr(65 + rem) + out
        n = n // 26 - 1
        if n < 0:
            break
    return out


def col_index(letters: str) -> int:
    n = 0
    for ch in letters:
        n = n * 26 + (ord(ch) - ord("A") + 1)
    return n - 1


def split_addr(addr: str):
    i = 0
    while i < len(addr) and addr[i].isalpha():
        i += 1
    return addr[:i], int(addr[i:])


def expand_target(target: str):
    if ":" in target:
        a, b = target.split(":", 1)
        ca, ra = split_addr(a)
        cb, rb = split_addr(b)
        c1, c2 = col_index(ca), col_index(cb)
        for r in range(min(ra, rb), max(ra, rb) + 1):
            for c in range(min(c1, c2), max(c1, c2) + 1):
                yield f"{col_letters(c)}{r}"
    else:
        yield target


def num_value(x):
    """Match the .grid generator's '0.####' numeric text formatting."""
    if isinstance(x, bool):
        return x
    if isinstance(x, int):
        return x
    xf = round(float(x), 4)
    if xf.is_integer():
        return int(xf)
    return xf


class Model:
    """Plain-data workbook model: cells, per-cell format tokens, column widths."""

    def __init__(self):
        self.sheets = []

    def sheet(self, name):
        sh = {"name": name, "cells": {}, "styles": {}, "widths": {}}
        self.sheets.append(sh)
        return sh


def put_text(sh, addr, value):
    sh["cells"][addr] = ("text", str(value))


def put_number(sh, addr, value):
    sh["cells"][addr] = ("number", num_value(value))


def put_formula(sh, addr, formula):
    sh["cells"][addr] = ("formula", str(formula))


def style_cell(sh, addr, token):
    sh["styles"][addr] = token


def style_range(sh, start_col, end_col, start_row, end_row, token):
    c1, c2 = col_index(start_col), col_index(end_col)
    for r in range(start_row, end_row + 1):
        for c in range(c1, c2 + 1):
            sh["styles"][f"{col_letters(c)}{r}"] = token


# ---------------------------------------------------------------------------
# Deterministic workbook definitions (mirror of benchmarks/generate_workbooks.ps1)
# ---------------------------------------------------------------------------


def build_w1():
    model = Model()

    # --- Assumptions ---
    sh = model.sheet("Assumptions")
    put_text(sh, "A1", "Assumption")
    put_text(sh, "B1", "Value")
    put_text(sh, "C1", "Note")
    for i in range(120):
        r = 2 + i
        n = i + 1
        put_text(sh, f"A{r}", f"Assumption {n:03d}")
        if i < 12:
            val = 0.01 + 0.001 * i
        else:
            val = 100 + 7.5 * i
        put_number(sh, f"B{r}", val)
        put_text(sh, f"C{r}", f"Driver {n:03d}")

    assumption_kpis = [
        ("Avg growth rate", "=AVERAGE(B2:B13)", "percent"),
        ("Total base", "=SUM(B14:B121)", "currency"),
        ("Max driver", "=MAX(B14:B121)", "number"),
        ("Min driver", "=MIN(B14:B121)", "number"),
        ("Driver count", "=COUNT(B14:B121)", "number"),
        ("Annual growth", "=ROUND(B123*12,4)", "percent"),
        ("Double avg", "=ROUND(AVERAGE(B2:B13)*2,4)", "number"),
        ("Above threshold", '=SUMIF(B14:B121,">1000")', "number"),
        ("Threshold count", '=COUNTIF(B14:B121,">1000")', "number"),
        ("Growth text", '=CONCAT(A2," growth")', "general"),
    ]
    for i, (label, formula, fmt) in enumerate(assumption_kpis):
        r = 123 + i
        put_text(sh, f"A{r}", label)
        put_formula(sh, f"B{r}", formula)
        if fmt != "general":
            style_cell(sh, f"B{r}", fmt)
    style_range(sh, "B", "B", 2, 13, "percent")
    style_range(sh, "B", "B", 14, 121, "currency")
    sh["widths"].update({"A": 24, "B": 14, "C": 18})

    # --- Revenue ---
    sh = model.sheet("Revenue")
    put_text(sh, "A1", "Line Item")
    for m in range(12):
        put_text(sh, f"{col_letters(1 + m)}1", f"M{m + 1:02d}")
    for i in range(40):
        r = 2 + i
        n = i + 1
        put_text(sh, f"A{r}", f"Revenue Line {n:02d}")
        if i < 24:
            assump_row = 14 + i * 2
            put_formula(sh, f"B{r}", f"=ROUND(Assumptions!B{assump_row}*Assumptions!$B$2,2)")
            for c in range(2, 13):
                col = col_letters(c)
                prev = col_letters(c - 1)
                put_formula(sh, f"{col}{r}", f"=ROUND({prev}{r}*(1+Assumptions!$B$3),2)")
        else:
            for c in range(1, 13):
                col = col_letters(c)
                val = 50 + ((r * 7 + c * 11) % 200) + 0.5
                put_number(sh, f"{col}{r}", val)
    style_range(sh, "B", "M", 2, 25, "currency")
    sh["widths"]["A"] = 20
    for c in range(1, 13):
        sh["widths"][col_letters(c)] = 12

    # --- Summary ---
    sh = model.sheet("Summary")
    for col, label in (("A", "Month"), ("B", "Revenue"), ("C", "Growth"), ("D", "Cumulative"), ("E", "Status")):
        put_text(sh, f"{col}1", label)
    for m in range(12):
        r = 2 + m
        put_text(sh, f"A{r}", f"M{m + 1:02d}")
        rev_col = col_letters(1 + m)
        put_formula(sh, f"B{r}", f"=SUM(Revenue!{rev_col}2:{rev_col}41)")
        if m == 0:
            put_formula(sh, f"C{r}", "=ROUND(B2/100000,4)")
            put_formula(sh, f"D{r}", "=B2")
        else:
            put_formula(sh, f"C{r}", f"=IF(B{r - 1}=0,0,ROUND((B{r}-B{r - 1})/B{r - 1},4))")
            put_formula(sh, f"D{r}", f"=D{r - 1}+B{r}")
        put_formula(sh, f"E{r}", f'=IF(B{r}>0,"OK","LOW")')
    style_range(sh, "B", "B", 2, 13, "currency")
    style_range(sh, "C", "C", 2, 13, "percent")
    style_range(sh, "D", "D", 2, 13, "currency")

    put_text(sh, "A15", "KPI")
    put_text(sh, "B15", "Value")
    summary_kpis = [
        ("Total revenue", "=SUM(B2:B13)", "currency"),
        ("Average revenue", "=AVERAGE(B2:B13)", "currency"),
        ("Max revenue", "=MAX(B2:B13)", "currency"),
        ("Min revenue", "=MIN(B2:B13)", "currency"),
        ("Month count", "=COUNT(B2:B13)", "number"),
        ("Month labels", "=COUNTA(A2:A13)", "number"),
        ("Rounded total", "=ROUND(B16,0)", "general"),
        ("Safe divide", "=IFERROR(B16/0,0)", "general"),
        ("Positive months", '=COUNTIF(B2:B13,">0")', "number"),
        ("Top month", '=VLOOKUP("M03",A2:B13,2,FALSE)', "currency"),
    ]
    for i, (label, formula, fmt) in enumerate(summary_kpis):
        r = 16 + i
        put_text(sh, f"A{r}", label)
        put_formula(sh, f"B{r}", formula)
        if fmt != "general":
            style_cell(sh, f"B{r}", fmt)
    sh["widths"].update({"A": 20, "B": 16, "C": 12, "D": 14, "E": 10})

    return model


def build_w2():
    model = Model()

    # --- Assumptions: 300 rows x 4 columns ---
    sh = model.sheet("Assumptions")
    put_text(sh, "A1", "Key")
    put_text(sh, "B1", "Value")
    put_text(sh, "C1", "Category")
    put_text(sh, "D1", "Weight")
    for i in range(300):
        r = 2 + i
        n = i + 1
        put_text(sh, f"A{r}", f"Assumption {n:03d}")
        if i < 30:
            b_val = 0.01 + 0.001 * i
        else:
            b_val = 50 + ((i * 13) % 500) + ((i % 4) * 0.25)
        put_number(sh, f"B{r}", b_val)
        put_text(sh, f"C{r}", f"Cat{(i % 20) + 1:02d}")
        d_val = 0.01 + ((i * 7) % 100) / 100.0
        put_number(sh, f"D{r}", d_val)
    for i in range(30):
        style_cell(sh, f"B{2 + i}", "percent")
    sh["widths"].update({"A": 20, "B": 14, "C": 14, "D": 12})

    # --- Drivers: 100 rows x 13 columns ---
    sh = model.sheet("Drivers")
    put_text(sh, "A1", "Driver")
    for m in range(12):
        put_text(sh, f"{col_letters(1 + m)}1", f"M{m + 1:02d}")
    for i in range(100):
        r = 2 + i
        put_text(sh, f"A{r}", f"Driver {i + 1:03d}")
        assump_row = 14 + (i % 100)
        put_formula(sh, f"B{r}", f"=ROUND(Assumptions!B{assump_row}*Assumptions!B2,4)")
        for c in range(2, 13):
            col = col_letters(c)
            prev = col_letters(c - 1)
            put_formula(sh, f"{col}{r}", f"=ROUND({prev}{r}*(1+Assumptions!$B$3),4)")
    sh["widths"]["A"] = 18
    for c in range(1, 13):
        sh["widths"][col_letters(c)] = 12

    # --- PnL: 500 rows x 13 columns ---
    sh = model.sheet("PnL")
    put_text(sh, "A1", "Account")
    for m in range(12):
        put_text(sh, f"{col_letters(1 + m)}1", f"M{m + 1:02d}")
    for i in range(500):
        r = 2 + i
        put_text(sh, f"A{r}", f"Account {i + 1:03d}")
        if i < 64:
            for c in range(1, 13):
                col = col_letters(c)
                driver_row = 2 + ((r * 7 + c * 3) % 100)
                assump_row = 2 + ((r * 5 + c * 11) % 300)
                put_formula(
                    sh,
                    f"{col}{r}",
                    f"=ROUND(Drivers!{col}{driver_row}*Assumptions!$D${assump_row},2)",
                )
        else:
            for c in range(1, 13):
                col = col_letters(c)
                val = 100 + ((r * 17 + c * 31) % 400) + ((r + c) % 4) * 0.25
                put_number(sh, f"{col}{r}", val)
    style_range(sh, "B", "M", 2, 65, "currency")
    sh["widths"]["A"] = 18
    for c in range(1, 13):
        sh["widths"][col_letters(c)] = 13

    # --- Rollup: 550 rows x 2 columns ---
    sh = model.sheet("Rollup")
    put_text(sh, "A1", "Metric")
    put_text(sh, "B1", "Value")
    for idx in range(550):
        r = 2 + idx
        put_text(sh, f"A{r}", f"Rollup {idx + 1:03d}")
        col = col_letters(1 + (idx % 12))
        if (idx % 12) == 0:
            key_num = 1 + ((idx * 3) % 300)
            put_formula(sh, f"B{r}", f'=VLOOKUP("Assumption {key_num:03d}",Assumptions!A2:D301,2,FALSE)')
        else:
            mod6 = idx % 6
            if mod6 == 0:
                f = f"=SUM(PnL!{col}2:{col}501)"
            elif mod6 == 1:
                f = f"=AVERAGE(PnL!{col}2:{col}501)"
            elif mod6 == 2:
                f = f'=SUMIF(PnL!{col}2:{col}501,">500")'
            elif mod6 == 3:
                f = f'=COUNTIF(PnL!{col}2:{col}501,">500")'
            elif mod6 == 4:
                f = f'=SUMIF(PnL!A2:A501,"Account 1*",PnL!{col}2:{col}501)'
            else:
                f = f"=COUNT(PnL!{col}2:{col}501)"
            put_formula(sh, f"B{r}", f)
    style_range(sh, "B", "B", 2, 551, "currency")
    sh["widths"].update({"A": 18, "B": 16})

    return model


def build_w3(rows=25000):
    model = Model()
    last_row = rows + 1

    # --- Data ---
    sh = model.sheet("Data")
    put_text(sh, "A1", "Category")
    put_text(sh, "B1", "Qty")
    put_text(sh, "C1", "Price")
    put_text(sh, "D1", "Total")
    for i in range(rows):
        r = 2 + i
        cat = f"Cat{(i % 20) + 1:02d}"
        qty = ((r * 7) % 100) + 1
        price = 10 + ((r * 13) % 90)
        put_text(sh, f"A{r}", cat)
        put_number(sh, f"B{r}", qty)
        put_number(sh, f"C{r}", price)
        put_formula(sh, f"D{r}", f"=B{r}*C{r}")
    sh["widths"].update({"A": 14, "B": 12, "C": 12, "D": 14})

    # --- Summary ---
    sh = model.sheet("Summary")
    put_text(sh, "A1", "Metric")
    put_text(sh, "B1", "Value")
    for idx in range(250):
        r = 2 + idx
        put_text(sh, f"A{r}", f"Rollup {idx + 1:03d}")
        mod7 = idx % 7
        if mod7 == 0:
            f = f"=SUM(Data!D2:D{last_row})"
        elif mod7 == 1:
            f = f"=AVERAGE(Data!B2:B{last_row})"
        elif mod7 == 2:
            cat = f"Cat{(idx % 20) + 1:02d}"
            f = f'=SUMIF(Data!A2:A{last_row},"{cat}",Data!D2:D{last_row})'
        elif mod7 == 3:
            f = f'=COUNTIF(Data!A2:A{last_row},"Cat0*")'
        elif mod7 == 4:
            f = f'=SUMIF(Data!D2:D{last_row},">500")'
        elif mod7 == 5:
            f = f"=COUNT(Data!B2:B{last_row})"
        else:
            f = f"=COUNTA(Data!A2:A{last_row})"
        put_formula(sh, f"B{r}", f)
    sh["widths"].update({"A": 18, "B": 16})

    return model


def build_w4():
    model = Model()
    sh = model.sheet("Sheet1")
    put_number(sh, "A1", 1)
    for r in range(2, 5002):
        put_formula(sh, f"A{r}", f"=A{r - 1}+1")
    for r in range(1, 201):
        put_formula(sh, f"B{r}", "=SUM(A1:A5001)")
    sh["widths"].update({"A": 12, "B": 14})
    return model


# ---------------------------------------------------------------------------
# .grid parser (validation subset: cells, format tokens, widths)
# ---------------------------------------------------------------------------


def parse_hemo_quoted(text: str) -> str:
    s = text.strip()
    if not (s.startswith('"') and s.endswith('"')):
        raise ValueError(f"expected quoted string: {text!r}")
    body = s[1:-1]
    out = []
    i = 0
    while i < len(body):
        ch = body[i]
        if ch == "\\" and i + 1 < len(body):
            nxt = body[i + 1]
            if nxt == "\\":
                out.append("\\")
            elif nxt == '"':
                out.append('"')
            elif nxt == "n":
                out.append("\n")
            elif nxt == "r":
                out.append("\r")
            elif nxt == "t":
                out.append("\t")
            else:
                out.append(nxt)
            i += 2
        else:
            out.append(ch)
            i += 1
    return "".join(out)


def parse_hemo(path: str):
    sheets = []
    cur = None
    with open(path, "r", encoding="utf-8") as f:
        text = f.read()
    for raw in text.split("\n"):
        line = raw.strip()
        if not line or line.startswith("#") or line == "hemo 1":
            continue
        if line.startswith("sheet "):
            cur = {
                "name": parse_hemo_quoted(line[len("sheet "):]),
                "cells": {},
                "styles": {},
                "widths": {},
            }
            sheets.append(cur)
            continue
        if cur is None:
            raise ValueError(f"line before sheet declaration in {path}: {line!r}")
        if line.startswith("format "):
            parts = line.split()
            target, token = parts[1], parts[2]
            for addr in expand_target(target):
                cur["styles"][addr] = token
            continue
        if line.startswith("width "):
            parts = line.split()
            cur["widths"][parts[1]] = int(parts[2])
            continue
        if line.startswith("height "):
            continue
        if ":" not in line:
            raise ValueError(f"unrecognized declaration in {path}: {line!r}")
        addr, rest = line.split(":", 1)
        rest = rest.strip()
        kind, payload = rest.split(" ", 1)
        if kind == "text":
            cur["cells"][addr.strip()] = ("text", parse_hemo_quoted(payload))
        elif kind == "formula":
            cur["cells"][addr.strip()] = ("formula", parse_hemo_quoted(payload))
        elif kind == "number":
            raw_num = payload.strip()
            if "." in raw_num or "e" in raw_num.lower():
                cur["cells"][addr.strip()] = ("number", float(raw_num))
            else:
                cur["cells"][addr.strip()] = ("number", int(raw_num))
        elif kind == "bool":
            cur["cells"][addr.strip()] = ("bool", payload.strip().lower() == "true")
        else:
            raise ValueError(f"unknown cell kind in {path}: {line!r}")
    return sheets


def verify_model_against_hemo(model, hemo_path: str):
    parsed = parse_hemo(hemo_path)
    if len(parsed) != len(model.sheets):
        raise AssertionError(
            f"{hemo_path}: sheet count mismatch (model {len(model.sheets)} vs hemo {len(parsed)})"
        )
    for ms, ps in zip(model.sheets, parsed):
        if ms["name"] != ps["name"]:
            raise AssertionError(f"{hemo_path}: sheet name mismatch {ms['name']!r} vs {ps['name']!r}")
        if ms["cells"] != ps["cells"]:
            diff_addrs = sorted(set(ms["cells"]) ^ set(ps["cells"]))[:5]
            changed = [
                a for a in sorted(set(ms["cells"]) & set(ps["cells"])) if ms["cells"][a] != ps["cells"][a]
            ][:5]
            raise AssertionError(
                f"{hemo_path}: cell mismatch on sheet {ms['name']} (only-one-side={diff_addrs}, changed={changed})"
            )
        if ms["styles"] != ps["styles"]:
            diff_addrs = sorted(set(ms["styles"]) ^ set(ps["styles"]))[:5]
            changed = [
                a for a in sorted(set(ms["styles"]) & set(ps["styles"])) if ms["styles"][a] != ps["styles"][a]
            ][:5]
            raise AssertionError(
                f"{hemo_path}: style mismatch on sheet {ms['name']} (only-one-side={diff_addrs}, changed={changed})"
            )
        if ms["widths"] != ps["widths"]:
            raise AssertionError(
                f"{hemo_path}: width mismatch on sheet {ms['name']}: {ms['widths']} vs {ps['widths']}"
            )
    return True


# ---------------------------------------------------------------------------
# .xlsx writer
# ---------------------------------------------------------------------------

NUM_FORMATS = {
    "currency": '"$"#,##0.00',
    "percent": "0.00%",
    "number": "0",
    "general": "General",
}


def num_format_for(token: str) -> str:
    if token.startswith("number:"):
        decimals = int(token.split(":", 1)[1])
        return "0" if decimals == 0 else "0." + ("0" * decimals)
    return NUM_FORMATS.get(token, "General")


def normalize_xlsx_zip(path: str):
    tmp = path + ".tmp"
    with zipfile.ZipFile(path, "r") as zin:
        entries = []
        for name in zin.namelist():
            data = zin.read(name)
            if name == "docProps/core.xml":
                data = re.sub(
                    rb"(<dcterms:modified[^>]*>)[^<]*(</dcterms:modified>)",
                    rb"\g<1>2026-01-01T00:00:00Z\g<2>",
                    data,
                )
            entries.append((name, data))
    fixed_dt = (2026, 1, 1, 0, 0, 0)
    with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as zout:
        for name, data in sorted(entries):
            info = zipfile.ZipInfo(name, date_time=fixed_dt)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o600 << 16
            zout.writestr(info, data)
    os.replace(tmp, path)


def _xlsx_cell_value(kind, val):
    if kind == "formula":
        return val if str(val).startswith("=") else "=" + str(val)
    if kind == "number":
        return num_value(val)
    if kind == "bool":
        return bool(val)
    return str(val)


def write_xlsx(model, path: str, write_only: bool = False):
    from openpyxl import Workbook
    from openpyxl.cell import WriteOnlyCell

    fixed = datetime.datetime(2026, 1, 1, 0, 0, 0)
    if write_only:
        wb = Workbook(write_only=True)
    else:
        wb = Workbook()

    for idx, sh in enumerate(model.sheets):
        if write_only:
            ws = wb.create_sheet(title=sh["name"])
        elif idx == 0:
            ws = wb.active
            ws.title = sh["name"]
        else:
            ws = wb.create_sheet(title=sh["name"])
        for col, width in sorted(sh["widths"].items()):
            ws.column_dimensions[col].width = width

        if write_only:
            # Derive the used rectangle and stream rows in row-major order.
            max_row, max_col = 0, 0
            for addr in sh["cells"]:
                col, row = split_addr(addr)
                max_row = max(max_row, row)
                max_col = max(max_col, col_index(col) + 1)
            for r in range(1, max_row + 1):
                row_vals = []
                for c in range(1, max_col + 1):
                    addr = f"{col_letters(c - 1)}{r}"
                    entry = sh["cells"].get(addr)
                    token = sh["styles"].get(addr)
                    if entry is None and token is None:
                        row_vals.append(None)
                        continue
                    if token is not None or entry is None:
                        cell = WriteOnlyCell(ws)
                        if entry is not None:
                            cell.value = _xlsx_cell_value(entry[0], entry[1])
                        if token is not None:
                            cell.number_format = num_format_for(token)
                        row_vals.append(cell)
                    else:
                        row_vals.append(_xlsx_cell_value(entry[0], entry[1]))
                ws.append(row_vals)
        else:
            for addr in sorted(sh["cells"], key=lambda a: (split_addr(a)[1], col_index(split_addr(a)[0]))):
                kind, val = sh["cells"][addr]
                cell = ws[addr]
                cell.value = _xlsx_cell_value(kind, val)
                token = sh["styles"].get(addr)
                if token is not None:
                    cell.number_format = num_format_for(token)
            for addr, token in sh["styles"].items():
                if addr not in sh["cells"]:
                    ws[addr].number_format = num_format_for(token)

    wb.properties.creator = "Hemogrid benchmark generator"
    wb.properties.lastModifiedBy = "Hemogrid benchmark generator"
    wb.properties.title = "Hemogrid benchmark workbook"
    wb.properties.created = fixed
    wb.properties.modified = fixed
    os.makedirs(os.path.dirname(path), exist_ok=True)
    wb.save(path)
    normalize_xlsx_zip(path)
    return path


# ---------------------------------------------------------------------------
# Metadata measurement
# ---------------------------------------------------------------------------

CATALOG = [
    {
        "key": "w1",
        "name": "w1_small_model",
        "builder": build_w1,
        "write_only": False,
        "slice_range": "A1:C50",
        "diff_sheet": "Assumptions",
        "diff_cell": "B123",
        "diff_old": "=AVERAGE(B2:B13)",
        "diff_new": "=AVERAGE(B2:B13)+1",
    },
    {
        "key": "w2",
        "name": "w2_medium_model",
        "builder": build_w2,
        "write_only": False,
        "slice_range": "A1:D50",
        "diff_sheet": "Drivers",
        "diff_cell": "B2",
        "diff_old": "=ROUND(Assumptions!B14*Assumptions!B2,4)",
        "diff_new": "=ROUND(Assumptions!B14*Assumptions!B2,4)+1",
    },
    {
        "key": "w3",
        "name": "w3_large_dataset",
        "builder": build_w3,
        "write_only": True,
        "slice_range": "A1:D50",
        "diff_sheet": "Data",
        "diff_cell": "D2",
        "diff_old": "=B2*C2",
        "diff_new": "=B2*C2+1",
    },
    {
        "key": "w4",
        "name": "w4_deep_chain",
        "builder": build_w4,
        "write_only": False,
        "slice_range": "A1:B50",
        "diff_sheet": "Sheet1",
        "diff_cell": "A2",
        "diff_old": "=A1+1",
        "diff_new": "=A1+2",
    },
]


def gzip_bytes(data: bytes) -> int:
    buf = io.BytesIO()
    with gzip.GzipFile(fileobj=buf, mode="wb", mtime=0) as gz:
        gz.write(data)
    return len(buf.getvalue())


def token_info(text_chars: int, byte_count: int):
    return {
        "chars": text_chars,
        "bytes": byte_count,
        "estimated_tokens": int(round(text_chars / 4.0)),
    }


def run_capture(args, cwd=None, timeout=180):
    proc = subprocess.run(
        args,
        cwd=cwd,
        capture_output=True,
        timeout=timeout,
    )
    return proc


def measure_xlsx_payload(path: str):
    total_xml_bytes = 0
    total_xml_chars = 0
    xml_entries = 0
    entries = 0
    with zipfile.ZipFile(path, "r") as zf:
        for info in zf.infolist():
            entries += 1
            if info.filename.lower().endswith(".xml"):
                data = zf.read(info.filename)
                total_xml_bytes += len(data)
                total_xml_chars += len(data.decode("utf-8", errors="replace"))
                xml_entries += 1
    return {
        "xlsx_zip_entries": entries,
        "xlsx_xml_entries": xml_entries,
        "xlsx_unzipped_xml_bytes": total_xml_bytes,
        "xlsx_unzipped_xml_chars": total_xml_chars,
    }


def unified_line_stats(old_text: str, new_text: str):
    diff = list(
        difflib.unified_diff(
            old_text.splitlines(),
            new_text.splitlines(),
            lineterm="",
            n=0,
        )
    )
    added = 0
    removed = 0
    for line in diff:
        if line.startswith("+++") or line.startswith("---"):
            continue
        if line.startswith("+"):
            added += 1
        elif line.startswith("-"):
            removed += 1
    return {"added": added, "removed": removed, "changed_lines": max(added, removed)}


def measure_hemo_diff(canonical_text: str, sheet_name: str, cell: str, old_formula: str, new_formula: str, tmpdir: str):
    old_line = f'{cell}: formula "{old_formula}"'
    new_line = f'{cell}: formula "{new_formula}"'
    old_lines = canonical_text.split("\n")
    matches = [i for i, ln in enumerate(old_lines) if ln == old_line]
    if len(matches) != 1:
        # The canonical file emits each sheet sequentially; search only the
        # matching sheet section when the same address/formula repeats.
        raise AssertionError(
            f"expected exactly one line {old_line!r} in canonical .grid, found {len(matches)}"
        )
    new_lines = list(old_lines)
    new_lines[matches[0]] = new_line
    new_text = "\n".join(new_lines)
    stats = unified_line_stats(canonical_text, new_text)

    # Cross-check with git's own text diff when git is available.
    git_numstat = None
    git = shutil.which("git")
    if git:
        old_path = os.path.join(tmpdir, "diff_old.grid")
        new_path = os.path.join(tmpdir, "diff_new.grid")
        with open(old_path, "w", encoding="utf-8", newline="\n") as f:
            f.write(canonical_text)
        with open(new_path, "w", encoding="utf-8", newline="\n") as f:
            f.write(new_text)
        proc = subprocess.run(
            [git, "diff", "--no-index", "--numstat", old_path, new_path],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
        )
        line = (proc.stdout or "").strip().splitlines()
        if line:
            parts = line[0].split("\t")
            if len(parts) >= 2 and parts[0].isdigit() and parts[1].isdigit():
                git_numstat = {"added": int(parts[0]), "removed": int(parts[1])}
    return stats, git_numstat


def measure_xlsx_diff(src_xlsx: str, sheet_name: str, cell: str, new_formula: str, tmpdir: str):
    from openpyxl import load_workbook

    edited_path = os.path.join(tmpdir, "diff_edited.xlsx")
    shutil.copyfile(src_xlsx, edited_path)
    wb = load_workbook(edited_path, data_only=False)
    ws = wb[sheet_name]
    ws[cell] = new_formula
    wb.save(edited_path)
    del wb

    changed_entries = []
    xml_added = 0
    xml_removed = 0
    xml_changed_pairs = 0
    with zipfile.ZipFile(src_xlsx, "r") as za, zipfile.ZipFile(edited_path, "r") as zb:
        names = sorted(set(za.namelist()) | set(zb.namelist()))
        for name in names:
            a = za.read(name) if name in za.namelist() else None
            b = zb.read(name) if name in zb.namelist() else None
            if a == b:
                continue
            changed_entries.append(name)
            if a is not None and b is not None and name.lower().endswith(".xml"):
                ta = a.decode("utf-8", errors="replace")
                tb = b.decode("utf-8", errors="replace")
                stats = unified_line_stats(ta, tb)
                xml_added += stats["added"]
                xml_removed += stats["removed"]
                xml_changed_pairs += stats["changed_lines"]

    git_binary = None
    git = shutil.which("git")
    if git:
        proc = subprocess.run(
            [git, "diff", "--no-index", "--numstat", src_xlsx, edited_path],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
        )
        line = (proc.stdout or "").strip().splitlines()
        if line:
            parts = line[0].split("\t")
            if len(parts) >= 2 and parts[0] == "-" and parts[1] == "-":
                git_binary = True
            elif len(parts) >= 2 and parts[0].isdigit():
                git_binary = False
    if git_binary is None:
        with open(src_xlsx, "rb") as f:
            git_binary = b"\x00" in f.read()

    return {
        "git_treats_as_binary": bool(git_binary),
        "changed_zip_entries": len(changed_entries),
        "changed_entry_names": changed_entries,
        "xml_added_lines": xml_added,
        "xml_removed_lines": xml_removed,
        "xml_changed_lines": xml_changed_pairs,
    }


def collect_metadata(entry, hemo_path, xlsx_path, canonical_text, canonical_bytes, hemo_exe, tmpdir):
    payload = measure_xlsx_payload(xlsx_path)

    slice_proc = run_capture(
        [hemo_exe, "read", hemo_path, "--range", entry["slice_range"], "--compact"]
    )
    slice_bytes = slice_proc.stdout
    slice_text = slice_bytes.decode("utf-8", errors="replace")
    if slice_proc.returncode != 0:
        raise RuntimeError(
            f"hemo read --compact failed for {hemo_path} --range {entry['slice_range']}: "
            f"exit {slice_proc.returncode} {slice_proc.stderr.decode('utf-8', errors='replace')[:300]}"
        )

    # 1-cell diff on .grid (canonical text) and .xlsx (temp copy).
    hemo_diff, hemo_git = measure_hemo_diff(
        canonical_text,
        entry["diff_sheet"],
        entry["diff_cell"],
        entry["diff_old"],
        entry["diff_new"],
        tmpdir,
    )
    xlsx_diff = measure_xlsx_diff(
        xlsx_path,
        entry["diff_sheet"],
        entry["diff_cell"],
        entry["diff_new"],
        tmpdir,
    )

    hemo_chars = len(canonical_text)
    return {
        "xlsx_bytes": os.path.getsize(xlsx_path),
        **payload,
        "hemo_original_bytes": os.path.getsize(hemo_path),
        "hemo_raw_bytes": len(canonical_bytes),
        "hemo_gzip_bytes": gzip_bytes(canonical_bytes),
        "hemo_lines": len(canonical_text.splitlines()),
        "tokens": {
            "hemo_raw": token_info(hemo_chars, len(canonical_bytes)),
            "xlsx_unzipped_xml": token_info(
                payload["xlsx_unzipped_xml_chars"], payload["xlsx_unzipped_xml_bytes"]
            ),
            "hemo_read_compact_slice": {
                "sheet": entry["slice_sheet"],
                "range": entry["slice_range"],
                "command": f"hemo read <{entry['name']}.grid> --range {entry['slice_range']} --compact",
                **token_info(len(slice_text), len(slice_bytes)),
            },
        },
        "diff": {
            "sheet": entry["diff_sheet"],
            "cell": entry["diff_cell"],
            "old_formula": entry["diff_old"],
            "new_formula": entry["diff_new"],
            "hemo": {
                "added_lines": hemo_diff["added"],
                "removed_lines": hemo_diff["removed"],
                "changed_lines": hemo_diff["changed_lines"],
                "git_numstat": hemo_git,
            },
            "xlsx": xlsx_diff,
        },
    }


def main():
    hemo_exe = find_hemo_exe()
    os.makedirs(WORKBOOKS_DIR, exist_ok=True)
    os.makedirs(RESULTS_DIR, exist_ok=True)

    try:
        import openpyxl
    except Exception as exc:
        raise RuntimeError("openpyxl is required to generate .xlsx workbooks") from exc

    models = {}
    for entry in CATALOG:
        hemo_path = os.path.join(WORKBOOKS_DIR, entry["name"] + ".grid")
        if not os.path.isfile(hemo_path):
            raise RuntimeError(
                f"missing {hemo_path}; run benchmarks/generate_workbooks.ps1 first"
            )
        model = entry["builder"]()
        verify_model_against_hemo(model, hemo_path)
        models[entry["key"]] = model

    results = []
    with tempfile.TemporaryDirectory(prefix="hemogrid_xlsx_meta_") as tmpdir:
        for entry in CATALOG:
            model = models[entry["key"]]
            hemo_path = os.path.join(WORKBOOKS_DIR, entry["name"] + ".grid")
            xlsx_path = os.path.join(WORKBOOKS_DIR, entry["name"] + ".xlsx")

            write_xlsx(model, xlsx_path, write_only=entry["write_only"])

            # Canonicalize a temp copy of the .grid workbook so the original stays intact.
            hemo_copy = os.path.join(tmpdir, entry["name"] + ".canon.grid")
            shutil.copyfile(hemo_path, hemo_copy)
            fmt_proc = run_capture([hemo_exe, "format", hemo_copy])
            if fmt_proc.returncode != 0:
                raise RuntimeError(
                    f"hemo format failed for {hemo_path}: exit {fmt_proc.returncode} "
                    f"{fmt_proc.stderr.decode('utf-8', errors='replace')[:300]}"
                )
            with open(hemo_copy, "rb") as f:
                canonical_bytes = f.read()
            canonical_text = canonical_bytes.decode("utf-8")

            entry_data = dict(entry)
            entry_data["slice_sheet"] = model.sheets[0]["name"]
            meta = collect_metadata(
                entry_data, hemo_path, xlsx_path, canonical_text, canonical_bytes, hemo_exe, tmpdir
            )

            sheets_meta = []
            total_cells = 0
            total_formulas = 0
            for sh in model.sheets:
                n_formulas = sum(1 for k, _ in sh["cells"].values() if k == "formula")
                sheets_meta.append(
                    {
                        "name": sh["name"],
                        "populated_cells": len(sh["cells"]),
                        "formulas": n_formulas,
                    }
                )
                total_cells += len(sh["cells"])
                total_formulas += n_formulas

            results.append(
                {
                    "key": entry["key"],
                    "name": entry["name"],
                    "hemo_file": os.path.relpath(hemo_path, REPO_ROOT).replace("\\", "/"),
                    "xlsx_file": os.path.relpath(xlsx_path, REPO_ROOT).replace("\\", "/"),
                    "verified_against_hemo": True,
                    "structure": {
                        "sheet_names": [sh["name"] for sh in model.sheets],
                        "sheets": sheets_meta,
                        "populated_cells": total_cells,
                        "formula_cells": total_formulas,
                        "uses_write_only_mode": bool(entry["write_only"]),
                    },
                    **meta,
                }
            )
            print(
                f"Generated {entry['name']}.xlsx ({os.path.getsize(xlsx_path)} bytes compressed, "
                f"{meta['xlsx_unzipped_xml_bytes']} bytes unzipped XML, "
                f"{total_cells} cells, {total_formulas} formulas)"
            )

    report = {
        "schema_version": 1,
        "generated_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "generator": "benchmarks/generate_xlsx_workbooks.py",
        "toolchain": {
            "python": sys.version.split()[0],
            "openpyxl": openpyxl.__version__,
            "hemo_exe": os.path.relpath(hemo_exe, REPO_ROOT).replace("\\", "/")
            if hemo_exe.startswith(REPO_ROOT)
            else hemo_exe,
        },
        "notes": [
            "openpyxl cannot calculate formulas; .xlsx workbooks store formula strings with no cached values.",
            "hemo_raw_bytes/hemo_gzip_bytes are measured after canonical `hemo format` coalescing on a temp copy; originals are untouched.",
            "Estimated LLM tokens = round(chars / 4) deterministic approximation, reported alongside exact char/byte counts.",
            "1-cell edits change one formula cell in the canonical .grid and the same cell via openpyxl load/save in the .xlsx.",
            "Diff counts report changed lines (line pairs) plus added/removed unified diff lines over decompressed text; .xlsx compressed bytes are binary to git.",
        ],
        "workbooks": results,
    }

    out_path = METADATA_JSON
    tmp_out = out_path + ".tmp"
    with open(tmp_out, "w", encoding="utf-8", newline="\n") as f:
        json.dump(report, f, indent=2)
        f.write("\n")
    os.replace(tmp_out, out_path)
    print(f"Metadata written to {out_path}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"ERROR: {type(exc).__name__}: {exc}", file=sys.stderr)
        raise SystemExit(1)
