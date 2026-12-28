"""Deterministic seed and golden-reference generator for FinModel-Bench.

Writes under benchmarks/finmodel_bench/seeds/ and benchmarks/finmodel_bench/golden/:
  - seeds/t4_broken.{hemo,xlsx}   broken 3-sheet audit seed (circular ref, #DIV/0!, sign flip)
  - seeds/t5_baseline.{hemo,xlsx} clean 5-sheet 3-statement + DCF baseline
  - golden/t1_ref..t5_ref.{hemo,xlsx} golden reference solutions

The script is pure Python + openpyxl (no host calculation): .grid values are
computed by the small analytic Python models below, while .xlsx files store
formula strings without cached values (openpyxl cannot calculate).  Output is
deterministic: fixed document properties and normalized zip timestamps.
"""

from __future__ import annotations

import datetime
import json
import math
import os
import re
import shutil
import sys
import zipfile
from copy import deepcopy

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
SEEDS_DIR = os.path.join(SCRIPT_DIR, "seeds")
GOLDEN_DIR = os.path.join(SCRIPT_DIR, "golden")

TOLERANCE = 1e-4

# ---------------------------------------------------------------------------
# Small A1 / number helpers
# ---------------------------------------------------------------------------


def col_to_index(col: str) -> int:
    n = 0
    for ch in col:
        n = n * 26 + (ord(ch) - ord("A") + 1)
    return n - 1


def index_to_col(idx: int) -> str:
    idx += 1
    out = ""
    while idx > 0:
        idx, rem = divmod(idx - 1, 26)
        out = chr(ord("A") + rem) + out
    return out


def split_addr(addr: str):
    col = ""
    row = ""
    for ch in addr:
        if ch.isalpha():
            col += ch
        elif ch.isdigit():
            row += ch
    return col, int(row)


def addr_rc(addr: str):
    col, row = split_addr(addr)
    return row, col_to_index(col)


def range_addr(r1, c1, r2, c2) -> str:
    a = f"{index_to_col(c1)}{r1}"
    b = f"{index_to_col(c2)}{r2}"
    return a if a == b else f"{a}:{b}"


def format_number(x) -> str:
    if isinstance(x, bool):
        return "true" if x else "false"
    if isinstance(x, int):
        return str(x)
    xf = float(x)
    if math.isnan(xf) or math.isinf(xf):
        return str(xf)
    if xf == int(xf) and abs(xf) < 1e15:
        return str(int(xf))
    return repr(xf)


def escape_hemo_string(s: str) -> str:
    return (
        s.replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("\n", "\\n")
        .replace("\r", "\\r")
        .replace("\t", "\\t")
    )


# ---------------------------------------------------------------------------
# Analytic financial functions (match the .grid formulas exactly)
# ---------------------------------------------------------------------------


def pmt(rate: float, nper: float, pv: float) -> float:
    if rate == 0.0:
        return -pv / nper
    f = (1.0 + rate) ** nper
    return -pv * rate * f / (f - 1.0)


def irr(cfs, lo=-0.9999, hi=10.0, tol=1e-12):
    def npv(r):
        return sum(cf / ((1.0 + r) ** (i + 1)) for i, cf in enumerate(cfs))

    flo = npv(lo)
    fhi = npv(hi)
    if flo * fhi > 0:
        prev_r, prev_f = lo, flo
        found = False
        steps = 2000
        for k in range(1, steps + 1):
            r = lo + (hi - lo) * k / steps
            fr = npv(r)
            if prev_f * fr <= 0:
                lo, hi = prev_r, r
                flo, fhi = prev_f, fr
                found = True
                break
            prev_r, prev_f = r, fr
        if not found:
            raise ValueError("IRR did not bracket a root")
    for _ in range(200):
        mid = (lo + hi) / 2.0
        fm = npv(mid)
        if abs(fm) < tol:
            return mid
        if flo * fm <= 0:
            hi, fhi = mid, fm
        else:
            lo, flo = mid, fm
    return (lo + hi) / 2.0


# ---------------------------------------------------------------------------
# Model container + writers
# ---------------------------------------------------------------------------


def new_model():
    return {"sheets": []}


def add_sheet(model, name):
    sheet = {"name": name, "cells": {}, "styles": {}}
    model["sheets"].append(sheet)
    return sheet


def put(sheet, addr, kind, value):
    sheet["cells"][addr] = (kind, value)


def style(sheet, addr, num_fmt=None, bold=None):
    props = sheet["styles"].setdefault(addr, {})
    if num_fmt is not None:
        props["num_fmt"] = num_fmt
    if bold is not None:
        props["bold"] = bool(bold)


def style_range(sheet, start_col, end_col, start_row, end_row, num_fmt=None, bold=None):
    c1, c2 = col_to_index(start_col), col_to_index(end_col)
    for r in range(start_row, end_row + 1):
        for ci in range(c1, c2 + 1):
            style(sheet, f"{index_to_col(ci)}{r}", num_fmt=num_fmt, bold=bold)


def write_hemo(model, path):
    blocks = []
    for sheet in model["sheets"]:
        block = [f'sheet "{escape_hemo_string(sheet["name"])}"', ""]
        for addr in sorted(sheet["cells"], key=addr_rc):
            kind, val = sheet["cells"][addr]
            if kind == "text":
                block.append(f'{addr}: text "{escape_hemo_string(str(val))}"')
            elif kind == "number":
                block.append(f"{addr}: number {format_number(val)}")
            elif kind == "bool":
                block.append(f"{addr}: bool {'true' if val else 'false'}")
            elif kind == "formula":
                block.append(f'{addr}: formula "{escape_hemo_string(str(val))}"')
            else:
                raise ValueError(f"unknown cell kind {kind}")
        prop_order = {"num_fmt": 0, "bold": 1}
        for addr in sorted(sheet["styles"], key=addr_rc):
            props = sheet["styles"][addr]
            for prop in sorted(props, key=lambda p: prop_order.get(p, 9)):
                value = props[prop]
                if prop == "num_fmt":
                    token = format_hemo_format_token(value)
                    block.append(f"format {addr} {token}")
                elif prop == "bold":
                    if value:
                        block.append(f"format {addr} bold")
        blocks.append("\n".join(block))
    text = "hemo 1\n" + "\n\n".join(blocks) + "\n"
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    return path


def format_hemo_format_token(value):
    if isinstance(value, tuple) and value[0] == "number":
        return "number" if value[1] == 0 else f"number:{value[1]}"
    return str(value)


def _xlsx_num_format(token) -> str:
    if token == "currency":
        return '"$"#,##0.00'
    if token == "percent":
        return "0.00%"
    if token == "general":
        return "General"
    if isinstance(token, tuple) and token[0] == "number":
        return "0" if token[1] == 0 else "0." + ("0" * token[1])
    return "General"


def normalize_xlsx_zip(path):
    tmp = path + ".tmp"
    with zipfile.ZipFile(path, "r") as zin:
        entries = []
        for name in zin.namelist():
            data = zin.read(name)
            if name == "docProps/core.xml":
                # openpyxl stamps modified time on save; force a fixed timestamp.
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


def write_xlsx(model, path):
    try:
        from openpyxl import Workbook
        from openpyxl.styles import Font
    except Exception as exc:  # pragma: no cover
        raise RuntimeError("openpyxl is required to write .xlsx seeds/goldens") from exc

    wb = Workbook()
    for idx, sheet in enumerate(model["sheets"]):
        if idx == 0:
            ws = wb.active
            ws.title = sheet["name"]
        else:
            ws = wb.create_sheet(title=sheet["name"])
        for addr, (kind, val) in sheet["cells"].items():
            cell = ws[addr]
            if kind == "formula":
                cell.value = str(val) if str(val).startswith("=") else "=" + str(val)
            elif kind == "text":
                cell.value = str(val)
            elif kind == "number":
                cell.value = float(val) if isinstance(val, float) and not val.is_integer() else int(val) if float(val).is_integer() else val
            elif kind == "bool":
                cell.value = bool(val)
        for addr, props in sheet["styles"].items():
            cell = ws[addr]
            if "num_fmt" in props:
                cell.number_format = _xlsx_num_format(props["num_fmt"])
            if props.get("bold"):
                cell.font = Font(bold=True)

    fixed = datetime.datetime(2026, 1, 1, 0, 0, 0)
    wb.properties.creator = "FinModel-Bench"
    wb.properties.lastModifiedBy = "FinModel-Bench"
    wb.properties.title = "FinModel-Bench"
    wb.properties.created = fixed
    wb.properties.modified = fixed
    os.makedirs(os.path.dirname(path), exist_ok=True)
    wb.save(path)
    normalize_xlsx_zip(path)
    return path


# ---------------------------------------------------------------------------
# T1: 12-month operating budget & variance
# ---------------------------------------------------------------------------

T1_BUDGET = [12000, 12500, 13000, 13500, 14000, 14500, 15000, 15000, 15500, 16000, 16500, 17000]
T1_ACTUAL = [11800, 12750, 12600, 13800, 14200, 14900, 14800, 15250, 15700, 15800, 16750, 17200]
MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]


def t1_values(budget=None, actual=None):
    b = list(T1_BUDGET if budget is None else budget)
    a = list(T1_ACTUAL if actual is None else actual)
    cells = {}
    cells["A1"] = "Month"
    cells["B1"] = "Budget"
    cells["C1"] = "Actual"
    cells["D1"] = "Variance $"
    cells["E1"] = "Variance %"
    for i in range(12):
        r = i + 2
        dv = a[i] - b[i]
        cells[f"A{r}"] = MONTHS[i]
        cells[f"B{r}"] = float(b[i])
        cells[f"C{r}"] = float(a[i])
        cells[f"D{r}"] = float(dv)
        cells[f"E{r}"] = float(dv / b[i]) if b[i] != 0 else 0.0
    tb, ta = sum(b), sum(a)
    td = ta - tb
    cells["A14"] = "Total"
    cells["B14"] = float(tb)
    cells["C14"] = float(ta)
    cells["D14"] = float(td)
    cells["E14"] = float(td / tb) if tb != 0 else 0.0
    return {"Budget": cells}


def build_t1_model():
    model = new_model()
    sh = add_sheet(model, "Budget")
    put(sh, "A1", "text", "Month")
    put(sh, "B1", "text", "Budget")
    put(sh, "C1", "text", "Actual")
    put(sh, "D1", "text", "Variance $")
    put(sh, "E1", "text", "Variance %")
    for i in range(12):
        r = i + 2
        put(sh, f"A{r}", "text", MONTHS[i])
        put(sh, f"B{r}", "number", T1_BUDGET[i])
        put(sh, f"C{r}", "number", T1_ACTUAL[i])
        put(sh, f"D{r}", "formula", f"=C{r}-B{r}")
        put(sh, f"E{r}", "formula", f"=D{r}/B{r}")
    put(sh, "A14", "text", "Total")
    put(sh, "B14", "formula", "=SUM(B2:B13)")
    put(sh, "C14", "formula", "=SUM(C2:C13)")
    put(sh, "D14", "formula", "=SUM(D2:D13)")
    put(sh, "E14", "formula", "=D14/B14")
    style_range(sh, "A", "E", 1, 1, bold=True)
    style_range(sh, "B", "D", 2, 14, num_fmt="currency")
    style_range(sh, "E", "E", 2, 14, num_fmt="percent")
    return model


# ---------------------------------------------------------------------------
# 3-statement (and optional DCF) model builder used by T2, T5 seed/golden
# ---------------------------------------------------------------------------

DEFAULTS = {
    "base_rev": 2000000.0,
    "growth": 0.10,
    "cogs_pct": 0.40,
    "opex_pct": 0.25,
    "tax": 0.25,
    "capex_pct": 0.08,
    "da_pct": 0.06,
    "debt": 1500000.0,
    "int_rate": 0.06,
    "loan_term": 6.0,
    "wacc": 0.10,
    "tg": 0.025,
    "init_cash": 600000.0,
    "init_ppe": 1400000.0,
}


def statement_calc(
    n_years,
    include_dcf,
    include_lookup,
    base_rev=2000000.0,
    growth=0.10,
    cogs_pct=0.40,
    opex_pct=0.25,
    tax=0.25,
    capex_pct=0.08,
    da_pct=0.06,
    debt=1500000.0,
    int_rate=0.06,
    loan_term=6.0,
    wacc=0.10,
    tg=0.025,
    init_cash=600000.0,
    init_ppe=1400000.0,
    other_opex=None,
):
    """Analytic replica of the .grid formulas."""
    n = n_years
    if other_opex is None:
        other = [0.0] * n
    else:
        other = [float(x) for x in other_opex]
        if len(other) != n:
            raise ValueError("other_opex length must equal n_years")
    payment = pmt(int_rate, loan_term, -debt)
    equity = init_cash + init_ppe - debt
    years = [2026 + i for i in range(n)]
    rev, cogs, gp, opex, ebitda, da, ebit, interest = [], [], [], [], [], [], [], []
    ebt, taxes, ni, capex, principal, cfo, cfi, cff = [], [], [], [], [], [], [], []
    beg_cash, end_cash = [], []
    bs_debt, re, ppe, cash, ta, tle, check = [], [], [], [], [], [], []
    prev_debt = debt
    prev_cash = init_cash
    prev_ppe = init_ppe
    prev_re = 0.0
    for i in range(n):
        r = base_rev * (1.0 + growth) ** (i + 1)
        c = r * cogs_pct
        g = r - c
        o = r * opex_pct
        e_b = g - o - other[i]
        d = r * da_pct
        e_i = e_b - d
        it = debt * int_rate if i == 0 else prev_debt * int_rate
        eb_t = e_i - it
        tx = eb_t * tax
        net = eb_t - tx
        cx = r * capex_pct
        pr = it - payment
        cfo_i = net + d
        cfi_i = -cx
        cff_i = pr
        beg = prev_cash
        end = beg + cfo_i + cfi_i + cff_i
        new_debt = prev_debt + pr
        new_ppe = prev_ppe + cx - d
        new_re = prev_re + net
        total_assets = end + new_ppe
        total_le = new_debt + equity + new_re
        chk = round(total_assets - total_le, 6)
        rev.append(r)
        cogs.append(c)
        gp.append(g)
        opex.append(o)
        ebitda.append(e_b)
        da.append(d)
        ebit.append(e_i)
        interest.append(it)
        ebt.append(eb_t)
        taxes.append(tx)
        ni.append(net)
        capex.append(cx)
        principal.append(pr)
        cfo.append(cfo_i)
        cfi.append(cfi_i)
        cff.append(cff_i)
        beg_cash.append(beg)
        end_cash.append(end)
        bs_debt.append(new_debt)
        re.append(new_re)
        ppe.append(new_ppe)
        cash.append(end)
        ta.append(total_assets)
        tle.append(total_le)
        check.append(chk)
        prev_debt = new_debt
        prev_cash = end
        prev_ppe = new_ppe
        prev_re = new_re

    result = {
        "years": years,
        "rev": rev,
        "cogs": cogs,
        "gp": gp,
        "opex": opex,
        "other": other,
        "ebitda": ebitda,
        "da": da,
        "ebit": ebit,
        "interest": interest,
        "ebt": ebt,
        "taxes": taxes,
        "ni": ni,
        "capex": capex,
        "principal": principal,
        "cfo": cfo,
        "cfi": cfi,
        "cff": cff,
        "beg_cash": beg_cash,
        "end_cash": end_cash,
        "bs_debt": bs_debt,
        "re": re,
        "ppe": ppe,
        "cash": cash,
        "ta": ta,
        "tle": tle,
        "check": check,
        "equity": equity,
        "init_cash": init_cash,
        "init_ppe": init_ppe,
        "debt": debt,
        "base_rev": base_rev,
        "growth": growth,
        "cogs_pct": cogs_pct,
        "opex_pct": opex_pct,
        "tax": tax,
        "capex_pct": capex_pct,
        "da_pct": da_pct,
        "int_rate": int_rate,
        "loan_term": loan_term,
        "wacc": wacc,
        "tg": tg,
        "include_dcf": include_dcf,
        "include_lookup": include_lookup,
        "n_years": n,
    }
    if include_dcf:
        fcf = [ebit[i] * (1.0 - tax) + da[i] - capex[i] for i in range(n)]
        df = [1.0 / ((1.0 + wacc) ** (i + 1)) for i in range(n)]
        pv = [fcf[i] * df[i] for i in range(n)]
        sum_pv = sum(pv)
        npv = sum(fcf[i] / ((1.0 + wacc) ** (i + 1)) for i in range(n))
        tv = fcf[-1] * (1.0 + tg) / (wacc - tg)
        pv_tv = tv / ((1.0 + wacc) ** n)
        ev = npv + pv_tv
        equity_cf = [-equity] + [cfo[i] + cfi[i] + cff[i] for i in range(n)]
        eq_irr = irr(equity_cf)
        result.update(
            {
                "fcf": fcf,
                "df": df,
                "pv": pv,
                "sum_pv": sum_pv,
                "npv": npv,
                "tv": tv,
                "pv_tv": pv_tv,
                "ev": ev,
                "equity_cf": equity_cf,
                "eq_irr": eq_irr,
            }
        )
    return result


def statement_expected(n_years, include_dcf, include_lookup, **overrides):
    params = dict(
        base_rev=2000000.0,
        growth=0.10,
        cogs_pct=0.40,
        opex_pct=0.25,
        tax=0.25,
        capex_pct=0.08,
        da_pct=0.06,
        debt=1500000.0,
        int_rate=0.06,
        loan_term=6.0,
        wacc=0.10,
        tg=0.025,
        init_cash=600000.0,
        init_ppe=1400000.0,
        other_opex=None,
    )
    params.update(overrides)
    other_opex = params.pop("other_opex")
    inserted = other_opex is not None
    r = statement_calc(n_years, include_dcf, include_lookup, other_opex=other_opex, **params)
    n = n_years
    cols = [index_to_col(i + 1) for i in range(n)]  # B..
    out = {}

    assumptions = {
        "B2": r["base_rev"],
        "B3": r["growth"],
        "B4": r["cogs_pct"],
        "B5": r["opex_pct"],
        "B6": r["tax"],
        "B7": r["capex_pct"],
        "B8": r["da_pct"],
        "B9": r["debt"],
        "B10": r["int_rate"],
        "B11": r["loan_term"],
        "B12": r["wacc"],
        "B13": r["tg"],
        "B14": 46387.0,  # DATE(2026,12,31) serial used across Hemogrid/xlsx
        "B15": r["init_cash"],
        "B16": r["init_ppe"],
        "B17": r["equity"],
    }
    out["Assumptions"] = assumptions

    is_cells = {}
    for i, col in enumerate(cols):
        is_cells[f"{col}1"] = float(r["years"][i])
        is_cells[f"{col}2"] = r["rev"][i]
        is_cells[f"{col}3"] = r["cogs"][i]
        is_cells[f"{col}4"] = r["gp"][i]
        is_cells[f"{col}5"] = r["opex"][i]
        if inserted:
            is_cells[f"{col}6"] = r["other"][i]
            is_cells[f"{col}7"] = r["ebitda"][i]
            is_cells[f"{col}8"] = r["da"][i]
            is_cells[f"{col}9"] = r["ebit"][i]
            is_cells[f"{col}10"] = r["interest"][i]
            is_cells[f"{col}11"] = r["ebt"][i]
            is_cells[f"{col}12"] = r["taxes"][i]
            is_cells[f"{col}13"] = r["ni"][i]
        else:
            is_cells[f"{col}6"] = r["ebitda"][i]
            is_cells[f"{col}7"] = r["da"][i]
            is_cells[f"{col}8"] = r["ebit"][i]
            is_cells[f"{col}9"] = r["interest"][i]
            is_cells[f"{col}10"] = r["ebt"][i]
            is_cells[f"{col}11"] = r["taxes"][i]
            is_cells[f"{col}12"] = r["ni"][i]
    out["IncomeStatement"] = is_cells

    bs_cells = {}
    for i, col in enumerate(cols):
        bs_cells[f"{col}1"] = float(r["years"][i])
        bs_cells[f"{col}2"] = r["cash"][i]
        bs_cells[f"{col}3"] = r["ppe"][i]
        bs_cells[f"{col}4"] = r["ta"][i]
        bs_cells[f"{col}5"] = r["bs_debt"][i]
        bs_cells[f"{col}6"] = r["equity"]
        bs_cells[f"{col}7"] = r["re"][i]
        bs_cells[f"{col}8"] = r["tle"][i]
        bs_cells[f"{col}9"] = r["check"][i]
    out["BalanceSheet"] = bs_cells

    cf_cells = {}
    for i, col in enumerate(cols):
        cf_cells[f"{col}1"] = float(r["years"][i])
        cf_cells[f"{col}2"] = r["ni"][i]
        cf_cells[f"{col}3"] = r["da"][i]
        cf_cells[f"{col}4"] = r["cfo"][i]
        cf_cells[f"{col}5"] = r["capex"][i]
        cf_cells[f"{col}6"] = r["cfi"][i]
        cf_cells[f"{col}7"] = r["principal"][i]
        cf_cells[f"{col}8"] = r["cff"][i]
        cf_cells[f"{col}9"] = r["beg_cash"][i]
        cf_cells[f"{col}10"] = r["end_cash"][i]
    out["CashFlow"] = cf_cells

    if include_dcf:
        dcf = {}
        for i, col in enumerate(cols):
            dcf[f"{col}1"] = float(r["years"][i])
            dcf[f"{col}2"] = r["fcf"][i]
            dcf[f"{col}3"] = r["df"][i]
            dcf[f"{col}4"] = r["pv"][i]
        dcf["B6"] = r["sum_pv"]
        dcf["B7"] = r["npv"]
        dcf["B8"] = r["tv"]
        dcf["B9"] = r["pv_tv"]
        dcf["B10"] = r["ev"]
        eq_cols = [index_to_col(i + 1) for i in range(n + 1)]  # B..
        for i, col in enumerate(eq_cols):
            dcf[f"{col}11"] = r["equity_cf"][i]
        dcf["B12"] = r["eq_irr"]
        dcf["B15"] = r["npv"]
        dcf["B16"] = r["pv_tv"]
        dcf["B17"] = r["ev"]
        dcf["B18"] = r["eq_irr"]
        dcf["B19"] = r["tv"]
        if include_lookup:
            dcf["B22"] = r["ev"]
            dcf["C22"] = 3.0
            dcf["B23"] = r["eq_irr"]
            dcf["C23"] = 4.0
            dcf["B24"] = r["tv"]
        out["DCF"] = dcf
    return out


def build_statement_model(
    n_years,
    include_dcf,
    include_lookup,
    growth=0.10,
    tax=0.25,
    other_opex=None,
):
    n = n_years
    cols = [index_to_col(i + 1) for i in range(n)]
    last = cols[-1]
    inserted = other_opex is not None
    if inserted:
        if len(other_opex) != n:
            raise ValueError("other_opex length must equal n_years")
    # Row map for IncomeStatement
    if inserted:
        row = {
            "rev": 2,
            "cogs": 3,
            "gp": 4,
            "opex": 5,
            "other": 6,
            "ebitda": 7,
            "da": 8,
            "ebit": 9,
            "int": 10,
            "ebt": 11,
            "tax": 12,
            "ni": 13,
        }
    else:
        row = {
            "rev": 2,
            "cogs": 3,
            "gp": 4,
            "opex": 5,
            "ebitda": 6,
            "da": 7,
            "ebit": 8,
            "int": 9,
            "ebt": 10,
            "tax": 11,
            "ni": 12,
        }

    model = new_model()

    # --- Assumptions -------------------------------------------------------
    sh = add_sheet(model, "Assumptions")
    put(sh, "A1", "text", "Assumption")
    put(sh, "B1", "text", "Value")
    put(sh, "A2", "text", "Base Revenue")
    put(sh, "B2", "number", 2000000)
    put(sh, "A3", "text", "Revenue Growth")
    put(sh, "B3", "number", growth)
    put(sh, "A4", "text", "COGS % of Revenue")
    put(sh, "B4", "number", 0.4)
    put(sh, "A5", "text", "OpEx % of Revenue")
    put(sh, "B5", "number", 0.25)
    put(sh, "A6", "text", "Tax Rate")
    put(sh, "B6", "number", tax)
    put(sh, "A7", "text", "CapEx % of Revenue")
    put(sh, "B7", "number", 0.08)
    put(sh, "A8", "text", "D&A % of Revenue")
    put(sh, "B8", "number", 0.06)
    put(sh, "A9", "text", "Debt Balance")
    put(sh, "B9", "number", 1500000)
    put(sh, "A10", "text", "Interest Rate")
    put(sh, "B10", "number", 0.06)
    put(sh, "A11", "text", "Loan Term (Years)")
    put(sh, "B11", "number", 6)
    put(sh, "A12", "text", "WACC")
    put(sh, "B12", "number", 0.1)
    put(sh, "A13", "text", "Terminal Growth Rate")
    put(sh, "B13", "number", 0.025)
    put(sh, "A14", "text", "Start Date")
    put(sh, "B14", "formula", "=DATE(2026,12,31)")
    put(sh, "A15", "text", "Initial Cash")
    put(sh, "B15", "number", 600000)
    put(sh, "A16", "text", "Initial PP&E")
    put(sh, "B16", "number", 1400000)
    put(sh, "A17", "text", "Common Equity")
    put(sh, "B17", "formula", "=B15+B16-B9")
    style(sh, "B2", num_fmt="currency")
    style_range(sh, "B", "B", 3, 8, num_fmt="percent")
    style(sh, "B9", num_fmt="currency")
    style_range(sh, "B", "B", 10, 13, num_fmt="percent")
    style_range(sh, "B", "B", 15, 17, num_fmt="currency")

    # --- IncomeStatement ---------------------------------------------------
    sh = add_sheet(model, "IncomeStatement")
    put(sh, "A1", "text", "Line Item")
    for i, col in enumerate(cols):
        put(sh, f"{col}1", "formula", f"=YEAR(EOMONTH(Assumptions!$B$14,{12 * i}))")
    put(sh, "A2", "text", "Revenue")
    put(sh, "A3", "text", "COGS")
    put(sh, "A4", "text", "Gross Profit")
    put(sh, "A5", "text", "OpEx")
    if inserted:
        put(sh, "A6", "text", "Other OpEx")
    put(sh, f"A{row['ebitda']}", "text", "EBITDA")
    put(sh, f"A{row['da']}", "text", "D&A")
    put(sh, f"A{row['ebit']}", "text", "EBIT")
    put(sh, f"A{row['int']}", "text", "Interest Expense")
    put(sh, f"A{row['ebt']}", "text", "EBT")
    put(sh, f"A{row['tax']}", "text", "Taxes")
    put(sh, f"A{row['ni']}", "text", "Net Income")
    for i, col in enumerate(cols):
        put(sh, f"{col}2", "formula", f"=Assumptions!$B$2*(1+Assumptions!$B$3)^{i + 1}")
        put(sh, f"{col}3", "formula", f"={col}2*Assumptions!$B$4")
        put(sh, f"{col}4", "formula", f"={col}2-{col}3")
        put(sh, f"{col}5", "formula", f"={col}2*Assumptions!$B$5")
        if inserted:
            put(sh, f"{col}6", "number", other_opex[i])
            put(sh, f"{col}7", "formula", f"={col}4-{col}5-{col}6")
        else:
            put(sh, f"{col}6", "formula", f"={col}4-{col}5")
        put(sh, f"{col}{row['da']}", "formula", f"={col}2*Assumptions!$B$8")
        put(sh, f"{col}{row['ebit']}", "formula", f"={col}{row['ebitda']}-{col}{row['da']}")
        if i == 0:
            put(sh, f"{col}{row['int']}", "formula", "=Assumptions!$B$9*Assumptions!$B$10")
        else:
            prev = cols[i - 1]
            put(sh, f"{col}{row['int']}", "formula", f"=BalanceSheet!{prev}5*Assumptions!$B$10")
        put(sh, f"{col}{row['ebt']}", "formula", f"={col}{row['ebit']}-{col}{row['int']}")
        put(sh, f"{col}{row['tax']}", "formula", f"={col}{row['ebt']}*Assumptions!$B$6")
        put(sh, f"{col}{row['ni']}", "formula", f"={col}{row['ebt']}-{col}{row['tax']}")
    style_range(sh, "B", last, 2, 2, num_fmt="currency")
    style_range(sh, "B", last, 3, row["ni"], num_fmt="currency")

    # --- BalanceSheet ------------------------------------------------------
    sh = add_sheet(model, "BalanceSheet")
    put(sh, "A1", "text", "Line Item")
    for col in cols:
        put(sh, f"{col}1", "formula", f"=IncomeStatement!{col}1")
    put(sh, "A2", "text", "Cash")
    put(sh, "A3", "text", "PP&E")
    put(sh, "A4", "text", "Total Assets")
    put(sh, "A5", "text", "Debt")
    put(sh, "A6", "text", "Common Equity")
    put(sh, "A7", "text", "Retained Earnings")
    put(sh, "A8", "text", "Total Liabilities and Equity")
    put(sh, "A9", "text", "Balance Check")
    for i, col in enumerate(cols):
        put(sh, f"{col}2", "formula", f"=CashFlow!{col}10")
        if i == 0:
            put(
                sh,
                f"{col}3",
                "formula",
                f"=Assumptions!$B$16+IncomeStatement!{col}2*Assumptions!$B$7-IncomeStatement!{col}{row['da']}",
            )
            put(sh, f"{col}5", "formula", f"=Assumptions!$B$9+CashFlow!{col}7")
            put(sh, f"{col}7", "formula", f"=IncomeStatement!{col}{row['ni']}")
        else:
            prev = cols[i - 1]
            put(
                sh,
                f"{col}3",
                "formula",
                f"={prev}3+IncomeStatement!{col}2*Assumptions!$B$7-IncomeStatement!{col}{row['da']}",
            )
            put(sh, f"{col}5", "formula", f"={prev}5+CashFlow!{col}7")
            put(sh, f"{col}7", "formula", f"={prev}7+IncomeStatement!{col}{row['ni']}")
        put(sh, f"{col}4", "formula", f"={col}2+{col}3")
        put(sh, f"{col}6", "formula", "=Assumptions!$B$17")
        put(sh, f"{col}8", "formula", f"={col}5+{col}6+{col}7")
        put(sh, f"{col}9", "formula", f"=ROUND({col}4-{col}8,6)")
    style_range(sh, "B", last, 2, 9, num_fmt="currency")

    # --- CashFlow ----------------------------------------------------------
    sh = add_sheet(model, "CashFlow")
    put(sh, "A1", "text", "Line Item")
    for col in cols:
        put(sh, f"{col}1", "formula", f"=IncomeStatement!{col}1")
    put(sh, "A2", "text", "Net Income")
    put(sh, "A3", "text", "D&A")
    put(sh, "A4", "text", "CFO")
    put(sh, "A5", "text", "CapEx")
    put(sh, "A6", "text", "CFI")
    put(sh, "A7", "text", "Debt Principal Repayment")
    put(sh, "A8", "text", "CFF")
    put(sh, "A9", "text", "Beginning Cash")
    put(sh, "A10", "text", "Ending Cash")
    for i, col in enumerate(cols):
        put(sh, f"{col}2", "formula", f"=IncomeStatement!{col}{row['ni']}")
        put(sh, f"{col}3", "formula", f"=IncomeStatement!{col}{row['da']}")
        put(sh, f"{col}4", "formula", f"={col}2+{col}3")
        put(sh, f"{col}5", "formula", f"=IncomeStatement!{col}2*Assumptions!$B$7")
        put(sh, f"{col}6", "formula", f"=-{col}5")
        put(
            sh,
            f"{col}7",
            "formula",
            f"=IncomeStatement!{col}{row['int']}-PMT(Assumptions!$B$10,Assumptions!$B$11,-Assumptions!$B$9)",
        )
        put(sh, f"{col}8", "formula", f"={col}7")
        if i == 0:
            put(sh, f"{col}9", "formula", "=Assumptions!$B$15")
        else:
            prev = cols[i - 1]
            put(sh, f"{col}9", "formula", f"={prev}10")
        put(sh, f"{col}10", "formula", f"={col}9+{col}4+{col}6+{col}8")
    style_range(sh, "B", last, 2, 10, num_fmt="currency")

    # --- DCF ---------------------------------------------------------------
    if include_dcf:
        sh = add_sheet(model, "DCF")
        put(sh, "A1", "text", "DCF")
        for col in cols:
            put(sh, f"{col}1", "formula", f"=IncomeStatement!{col}1")
        put(sh, "A2", "text", "Unlevered FCF")
        put(sh, "A3", "text", "Discount Factor")
        put(sh, "A4", "text", "PV of FCF")
        put(sh, "A6", "text", "Sum PV of FCF")
        put(sh, "A7", "text", "NPV of FCF")
        put(sh, "A8", "text", "Terminal Value")
        put(sh, "A9", "text", "PV of Terminal Value")
        put(sh, "A10", "text", "Enterprise Value")
        put(sh, "A11", "text", "Equity Cash Flow (t0..t5)")
        put(sh, "A12", "text", "Equity IRR")
        for i, col in enumerate(cols):
            put(
                sh,
                f"{col}2",
                "formula",
                f"=IncomeStatement!{col}{row['ebit']}*(1-Assumptions!$B$6)+IncomeStatement!{col}{row['da']}-IncomeStatement!{col}2*Assumptions!$B$7",
            )
            put(sh, f"{col}3", "formula", f"=1/(1+Assumptions!$B$12)^{i + 1}")
            put(sh, f"{col}4", "formula", f"={col}2*{col}3")
        put(sh, "B6", "formula", f"=SUM(B4:{last}4)")
        put(sh, "B7", "formula", f"=NPV(Assumptions!$B$12,B2:{last}2)")
        put(sh, "B8", "formula", f"={last}2*(1+Assumptions!$B$13)/(Assumptions!$B$12-Assumptions!$B$13)")
        put(sh, "B9", "formula", f"=B8/(1+Assumptions!$B$12)^{n}")
        put(sh, "B10", "formula", "=B7+B9")
        eq_cols = [index_to_col(i + 1) for i in range(n + 1)]
        put(sh, f"{eq_cols[0]}11", "formula", "=-Assumptions!$B$17")
        for i in range(n):
            put(
                sh,
                f"{eq_cols[i + 1]}11",
                "formula",
                f"=CashFlow!{cols[i]}4+CashFlow!{cols[i]}6+CashFlow!{cols[i]}8",
            )
        put(sh, "B12", "formula", f"=IRR(B11:{eq_cols[-1]}11)")
        put(sh, "A14", "text", "Metric")
        put(sh, "B14", "text", "Value")
        put(sh, "A15", "text", "NPV of FCF")
        put(sh, "B15", "formula", "=B7")
        put(sh, "A16", "text", "PV of Terminal Value")
        put(sh, "B16", "formula", "=B9")
        put(sh, "A17", "text", "Enterprise Value")
        put(sh, "B17", "formula", "=B10")
        put(sh, "A18", "text", "Equity IRR")
        put(sh, "B18", "formula", "=B12")
        put(sh, "A19", "text", "Terminal Value")
        put(sh, "B19", "formula", "=B8")
        if include_lookup:
            put(sh, "A21", "text", "Lookup Metric")
            put(sh, "B21", "text", "Selected Value")
            put(sh, "C21", "text", "Row Index")
            put(sh, "A22", "text", "Enterprise Value")
            put(sh, "B22", "formula", "=XLOOKUP(A22,A15:A19,B15:B19)")
            put(sh, "C22", "formula", "=MATCH(A22,A15:A19,0)")
            put(sh, "A23", "text", "Equity IRR")
            put(sh, "B23", "formula", "=XLOOKUP(A23,A15:A19,B15:B19)")
            put(sh, "C23", "formula", "=MATCH(A23,A15:A19,0)")
            put(sh, "A24", "text", "Terminal Value")
            put(sh, "B24", "formula", "=INDEX(B15:B19,MATCH(A24,A15:A19,0))")
            put(sh, "C24", "formula", "=INDEX(A15:A19,MATCH(A24,A15:A19,0))")
        style_range(sh, "B", last, 2, 4, num_fmt="currency")
        style_range(sh, "B", "B", 6, 10, num_fmt="currency")
        style_range(sh, "B", eq_cols[-1], 11, 11, num_fmt="currency")
        style_range(sh, "B", "B", 15, 19, num_fmt=("number", 4))
        style_range(sh, "B", "B", 22, 24, num_fmt=("number", 4))
    return model


# ---------------------------------------------------------------------------
# T3: 5-year unlevered FCF DCF + WACC/growth sensitivity grid + IRR
# ---------------------------------------------------------------------------

T3_GRID_WACCS = [0.08, 0.09, 0.10, 0.11, 0.12]
T3_GRID_GROWTHS = [0.015, 0.02, 0.025, 0.03, 0.035]


def t3_values(
    base_rev=2000000.0,
    growth=0.10,
    margin=0.20,
    tax=0.25,
    da_pct=0.06,
    capex_pct=0.08,
    wacc=0.10,
    tg=0.025,
    outlay=500000.0,
    grid_waccs=None,
    grid_growths=None,
):
    gw = list(T3_GRID_WACCS if grid_waccs is None else grid_waccs)
    gg = list(T3_GRID_GROWTHS if grid_growths is None else grid_growths)
    n = 5
    cols = [index_to_col(i + 1) for i in range(n)]  # B..F
    rev = [base_rev * (1.0 + growth) ** (i + 1) for i in range(n)]
    ebit = [r * margin for r in rev]
    taxes = [e * tax for e in ebit]
    nopat = [e - t for e, t in zip(ebit, taxes)]
    da = [r * da_pct for r in rev]
    capex = [r * capex_pct for r in rev]
    fcf = [nopat[i] + da[i] - capex[i] for i in range(n)]
    df = [1.0 / ((1.0 + wacc) ** (i + 1)) for i in range(n)]
    pv = [fcf[i] * df[i] for i in range(n)]
    sum_pv = sum(pv)
    tv = fcf[-1] * (1.0 + tg) / (wacc - tg)
    pv_tv = tv / ((1.0 + wacc) ** n)
    ev = sum_pv + pv_tv
    equity_cf = [-outlay] + fcf[:]
    eq_irr = irr(equity_cf)

    out = {}
    out["Assumptions"] = {
        "B2": float(base_rev),
        "B3": float(growth),
        "B4": float(margin),
        "B5": float(tax),
        "B6": float(da_pct),
        "B7": float(capex_pct),
        "B8": float(wacc),
        "B9": float(tg),
        "B10": float(outlay),
    }
    dcf = {}
    for i, col in enumerate(cols):
        dcf[f"{col}2"] = rev[i]
        dcf[f"{col}3"] = ebit[i]
        dcf[f"{col}4"] = taxes[i]
        dcf[f"{col}5"] = nopat[i]
        dcf[f"{col}6"] = da[i]
        dcf[f"{col}7"] = capex[i]
        dcf[f"{col}8"] = fcf[i]
        dcf[f"{col}9"] = df[i]
        dcf[f"{col}10"] = pv[i]
    dcf["B11"] = sum_pv
    dcf["B12"] = tv
    dcf["B13"] = pv_tv
    dcf["B14"] = ev
    dcf["B15"] = equity_cf[0]
    for i, col in enumerate(["C", "D", "E", "F", "G"]):
        dcf[f"{col}15"] = equity_cf[i + 1]
    dcf["B16"] = eq_irr
    out["DCF"] = dcf

    sens = {}
    for j, col in enumerate(["B", "C", "D", "E", "F"]):
        sens[f"{col}1"] = float(gw[j])
    for i, row in enumerate(range(2, 7)):
        sens[f"A{row}"] = float(gg[i])
    for i, row in enumerate(range(2, 7)):
        g = gg[i]
        for j, col in enumerate(["B", "C", "D", "E", "F"]):
            w = gw[j]
            npv = sum(fcf[k] / ((1.0 + w) ** (k + 1)) for k in range(n))
            tv_g = fcf[-1] * (1.0 + g) / (w - g)
            val = npv + tv_g / ((1.0 + w) ** n)
            sens[f"{col}{row}"] = val
    out["Sensitivity"] = sens
    return out


def build_t3_model(
    base_rev=2000000.0,
    growth=0.10,
    margin=0.20,
    tax=0.25,
    da_pct=0.06,
    capex_pct=0.08,
    wacc=0.10,
    tg=0.025,
    outlay=500000.0,
    grid_waccs=None,
    grid_growths=None,
):
    gw = list(T3_GRID_WACCS if grid_waccs is None else grid_waccs)
    gg = list(T3_GRID_GROWTHS if grid_growths is None else grid_growths)
    model = new_model()

    sh = add_sheet(model, "Assumptions")
    put(sh, "A1", "text", "Assumption")
    put(sh, "B1", "text", "Value")
    rows = [
        ("Base Revenue", base_rev, "currency"),
        ("Revenue Growth", growth, "percent"),
        ("EBIT Margin", margin, "percent"),
        ("Tax Rate", tax, "percent"),
        ("D&A % of Revenue", da_pct, "percent"),
        ("CapEx % of Revenue", capex_pct, "percent"),
        ("WACC", wacc, "percent"),
        ("Terminal Growth Rate", tg, "percent"),
        ("Initial Outlay", outlay, "currency"),
    ]
    for i, (label, val, fmt) in enumerate(rows):
        r = i + 2
        put(sh, f"A{r}", "text", label)
        put(sh, f"B{r}", "number", val)
        style(sh, f"B{r}", num_fmt=fmt)

    sh = add_sheet(model, "DCF")
    put(sh, "A1", "text", "Line Item")
    cols = ["B", "C", "D", "E", "F"]
    for i, col in enumerate(cols):
        put(sh, f"{col}1", "text", f"Year {i + 1}")
    labels = {
        2: "Revenue",
        3: "EBIT",
        4: "Taxes",
        5: "NOPAT",
        6: "D&A",
        7: "CapEx",
        8: "Unlevered FCF",
        9: "Discount Factor",
        10: "PV of FCF",
        11: "Sum PV of FCF",
        12: "Terminal Value",
        13: "PV of Terminal Value",
        14: "Enterprise Value",
        15: "Equity Cash Flow (t0..t5)",
        16: "Equity IRR",
    }
    for r, label in labels.items():
        put(sh, f"A{r}", "text", label)
    for i, col in enumerate(cols):
        put(sh, f"{col}2", "formula", f"=Assumptions!$B$2*(1+Assumptions!$B$3)^{i + 1}")
        put(sh, f"{col}3", "formula", f"={col}2*Assumptions!$B$4")
        put(sh, f"{col}4", "formula", f"={col}3*Assumptions!$B$5")
        put(sh, f"{col}5", "formula", f"={col}3-{col}4")
        put(sh, f"{col}6", "formula", f"={col}2*Assumptions!$B$6")
        put(sh, f"{col}7", "formula", f"={col}2*Assumptions!$B$7")
        put(sh, f"{col}8", "formula", f"={col}5+{col}6-{col}7")
        put(sh, f"{col}9", "formula", f"=1/(1+Assumptions!$B$8)^{i + 1}")
        put(sh, f"{col}10", "formula", f"={col}8*{col}9")
    put(sh, "B11", "formula", "=SUM(B10:F10)")
    put(sh, "B12", "formula", "=F8*(1+Assumptions!$B$9)/(Assumptions!$B$8-Assumptions!$B$9)")
    put(sh, "B13", "formula", "=B12/(1+Assumptions!$B$8)^5")
    put(sh, "B14", "formula", "=B11+B13")
    put(sh, "B15", "formula", "=-Assumptions!$B$10")
    put(sh, "C15", "formula", "=B8")
    put(sh, "D15", "formula", "=C8")
    put(sh, "E15", "formula", "=D8")
    put(sh, "F15", "formula", "=E8")
    put(sh, "G15", "formula", "=F8")
    put(sh, "B16", "formula", "=IRR(B15:G15)")
    style_range(sh, "B", "F", 2, 8, num_fmt="currency")
    style_range(sh, "B", "F", 9, 10, num_fmt=("number", 4))
    style_range(sh, "B", "B", 11, 14, num_fmt="currency")
    style_range(sh, "B", "G", 15, 15, num_fmt="currency")
    style(sh, "B16", num_fmt="percent")

    sh = add_sheet(model, "Sensitivity")
    put(sh, "A1", "text", "WACC vs Growth")
    gcols = ["B", "C", "D", "E", "F"]
    for j, col in enumerate(gcols):
        put(sh, f"{col}1", "number", gw[j])
        style(sh, f"{col}1", num_fmt="percent")
    for i, row in enumerate(range(2, 7)):
        put(sh, f"A{row}", "number", gg[i])
        style(sh, f"A{row}", num_fmt="percent")
        for col in gcols:
            put(
                sh,
                f"{col}{row}",
                "formula",
                f"=NPV({col}$1,DCF!$B$8:$F$8)+DCF!$F$8*(1+$A{row})/({col}$1-$A{row})/(1+{col}$1)^5",
            )
            style(sh, f"{col}{row}", num_fmt="currency")
    return model


# ---------------------------------------------------------------------------
# T4: audit & debug 3-sheet model (broken seed + golden fix)
# ---------------------------------------------------------------------------


def t4_values(
    units=10000.0,
    price=25.0,
    unit_cost=12.0,
    fixed_opex=30000.0,
    dep=8000.0,
    tax=0.25,
    batch=500.0,
    shared_pct=0.5,
):
    revenue = units * price
    cogs = units * unit_cost
    gp = revenue - cogs
    ebitda = gp - fixed_opex
    ebit = ebitda - dep
    taxes = ebit * tax
    ni = ebit - taxes
    ocf = ni + dep
    batches = units / batch
    rev_per_batch = revenue / batches
    shared_charge = fixed_opex * shared_pct
    alloc_shared = shared_charge * 2.0
    out = {
        "Assumptions": {
            "B2": float(units),
            "B3": float(price),
            "B4": float(unit_cost),
            "B5": float(fixed_opex),
            "B6": float(dep),
            "B7": float(tax),
            "B8": float(batch),
            "B9": float(batches),
            "B10": float(shared_pct),
        },
        "Operations": {
            "B2": revenue,
            "B3": cogs,
            "B4": gp,
            "B5": fixed_opex,
            "B6": ebitda,
            "B7": dep,
            "B8": ebit,
            "B9": taxes,
            "B10": ni,
            "B11": ocf,
            "B12": shared_charge,
        },
        "Summary": {
            "B2": revenue,
            "B3": gp,
            "B4": ebitda,
            "B5": ni,
            "B6": ocf,
            "B7": batches,
            "B8": rev_per_batch,
            "B9": alloc_shared,
        },
    }
    return out


def build_t4_model(broken=False, **overrides):
    p = dict(
        units=10000,
        price=25,
        unit_cost=12,
        fixed_opex=30000,
        dep=8000,
        tax=0.25,
        batch=500,
        shared_pct=0.5,
    )
    p.update(overrides)
    model = new_model()

    sh = add_sheet(model, "Assumptions")
    put(sh, "A1", "text", "Assumption")
    put(sh, "B1", "text", "Value")
    labels = [
        (2, "Units Sold", p["units"], "number"),
        (3, "Price per Unit", p["price"], "currency"),
        (4, "Unit Cost", p["unit_cost"], "currency"),
        (5, "Fixed OpEx", p["fixed_opex"], "currency"),
        (6, "Depreciation", p["dep"], "currency"),
        (7, "Tax Rate", p["tax"], "percent"),
        (8, "Batch Size", 0 if broken else p["batch"], "number"),
        (9, "Batches", None, None),
        (10, "Shared Services % of OpEx", p["shared_pct"], "percent"),
    ]
    for r, label, val, fmt in labels:
        put(sh, f"A{r}", "text", label)
        if r == 9:
            put(sh, "B9", "formula", "=B2/B8")
        else:
            put(sh, f"B{r}", "number", val)
            if fmt:
                style(sh, f"B{r}", num_fmt=fmt)

    sh = add_sheet(model, "Operations")
    put(sh, "A1", "text", "Line Item")
    put(sh, "B1", "text", "Amount")
    op_labels = {
        2: "Revenue",
        3: "COGS",
        4: "Gross Profit",
        5: "Fixed OpEx",
        6: "EBITDA",
        7: "Depreciation",
        8: "EBIT",
        9: "Taxes",
        10: "Net Income",
        11: "Operating Cash Flow",
        12: "Shared Services Charge",
    }
    for r, label in op_labels.items():
        put(sh, f"A{r}", "text", label)
    put(sh, "B2", "formula", "=Assumptions!$B$2*Assumptions!$B$3")
    put(sh, "B3", "formula", "=Assumptions!$B$2*Assumptions!$B$4")
    put(sh, "B4", "formula", "=B2-B3")
    put(sh, "B5", "formula", "=Assumptions!$B$5")
    put(sh, "B6", "formula", "=B4-B5")
    put(sh, "B7", "formula", "=Assumptions!$B$6")
    put(sh, "B8", "formula", "=B6-B7")
    put(sh, "B9", "formula", "=B8*Assumptions!$B$7")
    put(sh, "B10", "formula", "=B8-B9")
    put(sh, "B11", "formula", "=B10-B7" if broken else "=B10+B7")
    put(sh, "B12", "formula", "=Summary!B9" if broken else "=Assumptions!$B$5*Assumptions!$B$10")
    style_range(sh, "B", "B", 2, 12, num_fmt="currency")

    sh = add_sheet(model, "Summary")
    put(sh, "A1", "text", "Summary Metric")
    put(sh, "B1", "text", "Value")
    sum_labels = {
        2: "Revenue",
        3: "Gross Profit",
        4: "EBITDA",
        5: "Net Income",
        6: "Operating Cash Flow",
        7: "Batches",
        8: "Revenue per Batch",
        9: "Allocated Shared Services",
    }
    for r, label in sum_labels.items():
        put(sh, f"A{r}", "text", label)
    put(sh, "B2", "formula", "=Operations!B2")
    put(sh, "B3", "formula", "=Operations!B4")
    put(sh, "B4", "formula", "=Operations!B6")
    put(sh, "B5", "formula", "=Operations!B10")
    put(sh, "B6", "formula", "=Operations!B11")
    put(sh, "B7", "formula", "=Assumptions!B9")
    put(sh, "B8", "formula", "=B2/B7")
    put(sh, "B9", "formula", "=Operations!B12*2")
    style_range(sh, "B", "B", 2, 9, num_fmt="currency")
    return model


# ---------------------------------------------------------------------------
# Expected-value and task specification APIs (used by grade.py / self-test)
# ---------------------------------------------------------------------------

T5_OTHER_OPEX = [1000.0, 1100.0, 1200.0, 1300.0, 1400.0, 1500.0]


def expected_values(task, overrides=None):
    """Return {sheet_name: {addr: expected_numeric_value}} for a task."""
    ov = dict(overrides or {})
    if task == "T1":
        budget = list(T1_BUDGET)
        actual = list(T1_ACTUAL)
        if "budget" in ov:
            budget = list(ov["budget"])
        if "actual" in ov:
            actual = list(ov["actual"])
        if "budget0" in ov:
            budget[0] = float(ov["budget0"])
        return t1_values(budget, actual)
    if task == "T2":
        params = {"growth": ov.get("growth", 0.10), "tax": ov.get("tax", 0.25)}
        for k in ("base_rev", "cogs_pct", "opex_pct", "capex_pct", "da_pct", "debt", "int_rate", "loan_term", "init_cash", "init_ppe"):
            if k in ov:
                params[k] = ov[k]
        return statement_expected(3, False, False, **params)
    if task == "T3":
        keys = (
            "base_rev", "growth", "margin", "tax", "da_pct", "capex_pct",
            "wacc", "tg", "outlay", "grid_waccs", "grid_growths",
        )
        params = {k: ov[k] for k in keys if k in ov}
        return t3_values(**params)
    if task == "T4":
        keys = ("units", "price", "unit_cost", "fixed_opex", "dep", "tax", "batch", "shared_pct")
        params = {k: ov[k] for k in keys if k in ov}
        return t4_values(**params)
    if task == "T5":
        params = {
            "growth": ov.get("growth", 0.10),
            "tax": ov.get("tax", 0.30),
            "other_opex": ov.get("other_opex", list(T5_OTHER_OPEX)),
        }
        for k in ("base_rev", "cogs_pct", "opex_pct", "capex_pct", "da_pct", "debt", "int_rate", "loan_term", "wacc", "tg", "init_cash", "init_ppe"):
            if k in ov:
                params[k] = ov[k]
        return statement_expected(6, True, True, **params)
    raise ValueError(f"unknown task {task}")


def golden_model(task):
    if task == "T1":
        return build_t1_model()
    if task == "T2":
        return build_statement_model(3, False, False)
    if task == "T3":
        return build_t3_model()
    if task == "T4":
        return build_t4_model(broken=False)
    if task == "T5":
        return build_statement_model(6, True, True, tax=0.30, other_opex=list(T5_OTHER_OPEX))
    raise ValueError(f"unknown task {task}")


def model_formula_cells(model):
    out = []
    for sheet in model["sheets"]:
        cells = [
            (addr_rc(addr), addr)
            for addr, (kind, _val) in sheet["cells"].items()
            if kind == "formula"
        ]
        for _rc, addr in sorted(cells):
            out.append((sheet["name"], addr))
    return out


def t1_style_specs():
    specs = []
    for col in "ABCDE":
        specs.append(("Budget", f"{col}1", "bold", True))
    for r in range(2, 15):
        specs.append(("Budget", f"B{r}", "num_fmt", "currency"))
        specs.append(("Budget", f"C{r}", "num_fmt", "currency"))
        specs.append(("Budget", f"D{r}", "num_fmt", "currency"))
        specs.append(("Budget", f"E{r}", "num_fmt", "percent"))
    return specs


def task_spec(task):
    """Return grader spec (formula cells, numeric expectations, styles, sensitivity)."""
    model = golden_model(task)
    expected = expected_values(task)
    sheets = [s["name"] for s in model["sheets"]]
    numeric_cells = []
    for sheet in sheets:
        if sheet not in expected:
            continue
        for addr in sorted(expected[sheet], key=addr_rc):
            val = expected[sheet][addr]
            if isinstance(val, bool) or not isinstance(val, (int, float)):
                continue
            numeric_cells.append((sheet, addr, float(val)))
    formula_cells = model_formula_cells(model)
    sens_config = {
        "T1": {
            "mutations": [("Budget", "B2", 14000.0)],
            "overrides": {"budget0": 14000.0},
        },
        "T2": {
            "mutations": [("Assumptions", "B3", 0.12)],
            "overrides": {"growth": 0.12},
        },
        "T3": {
            "mutations": [
                ("Assumptions", "B3", 0.12),
                ("Sensitivity", "B1", 0.085),
            ],
            "overrides": {
                "growth": 0.12,
                "grid_waccs": [0.085, 0.09, 0.10, 0.11, 0.12],
            },
        },
        "T4": {
            "mutations": [("Assumptions", "B2", 12000.0)],
            "overrides": {"units": 12000.0},
        },
        "T5": {
            "mutations": [("Assumptions", "B6", 0.28)],
            "overrides": {"tax": 0.28},
        },
    }[task]
    tie_out = None
    if task == "T2":
        tie_out = ("BalanceSheet", ["B9", "C9", "D9"])
    elif task == "T5":
        tie_out = ("BalanceSheet", ["B9", "C9", "D9", "E9", "F9", "G9"])
    styles = t1_style_specs() if task == "T1" else []
    return {
        "task": task,
        "sheets": sheets,
        "formula_cells": formula_cells,
        "numeric_cells": numeric_cells,
        "styles": styles,
        "sensitivity": sens_config,
        "tie_out": tie_out,
        "explain_cell": ("IncomeStatement", "B7") if task == "T5" else None,
        "model": model,
        "expected": expected,
    }


def sensitivity_expected(task):
    spec = task_spec(task)
    ov = spec["sensitivity"]["overrides"]
    return expected_values(task, ov)


# ---------------------------------------------------------------------------
# Generation entry point
# ---------------------------------------------------------------------------


def generate_all(verbose=False):
    """Write all deterministic seeds, goldens, and xlsx counterparts."""
    os.makedirs(SEEDS_DIR, exist_ok=True)
    os.makedirs(GOLDEN_DIR, exist_ok=True)
    written = []

    def emit(model, path):
        if path.endswith(".grid"):
            write_hemo(model, path)
        else:
            write_xlsx(model, path)
        written.append(path)

    # Seeds
    t4_broken_model = build_t4_model(broken=True)
    t4_broken_no_cycle = deepcopy(t4_broken_model)  # def keeps formulas; xlsx writes formulas as strings
    t5_baseline_model = build_statement_model(5, True, True, tax=0.25)

    for ext in (".grid", ".xlsx"):
        emit(t4_broken_model, os.path.join(SEEDS_DIR, "t4_broken" + ext))
        emit(t5_baseline_model, os.path.join(SEEDS_DIR, "t5_baseline" + ext))

    # Golden references
    for task in ("T1", "T2", "T3", "T4", "T5"):
        gm = golden_model(task)
        for ext in (".grid", ".xlsx"):
            emit(gm, os.path.join(GOLDEN_DIR, f"{task.lower()}_ref{ext}"))

    if verbose:
        for p in written:
            print(p)
    return written


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    written = generate_all(verbose=False)
    print(
        json.dumps(
            {
                "ok": True,
                "generated": len(written),
                "seeds": sorted(os.path.basename(p) for p in written if os.sep + "seeds" + os.sep in p),
                "golden": sorted(os.path.basename(p) for p in written if os.sep + "golden" + os.sep in p),
            },
            indent=2,
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
