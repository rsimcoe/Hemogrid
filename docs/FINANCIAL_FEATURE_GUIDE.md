# Hemogrid Financial Analyst Formatting & Feature Scope Guide

This guide audits Hemogrid's current formatting capabilities against real-world **SEC (Regulation S-X) and Wall Street financial modeling standards**, and defines a clear **Include vs. Exclude** product boundary so Hemogrid stays fast, keyboard-first, plain-text diffable, and the best spreadsheet in the world for AI agents and financial analysts.

---

## 1. Audit of Current Hemogrid Formatting

Today (`src/model/core.blood`, `src/engine/engine.blood`, `src/codec/codec.blood`), `Style` supports:

| Property | Currently Implemented | Current Behavior / Gaps for Financial Analysts |
|---|---|---|
| `num_fmt` | `General`, `Number(u8)`, `Currency`, `Percent` | **No thousands comma separator** (`1200000` prints `1200000.00`). **No accounting parentheses** for negatives (`-$1200.00` instead of `($1,200.00)`). **No zero-dash** (`-`). **No date display format** (`DATE(2026,12,31)` prints serial `46387`). `Currency` and `Percent` hardcode 2 decimals. |
| `bold` | `bool` | Works cleanly. No `italic` (needed for margin % rows, units like *(in thousands)*, and footnotes). |
| `align` | `Auto`, `Left`, `Center`, `Right` | Numeric formulas right-align under `Auto` (P12A). **No `Center Across Selection`** (the standard non-merging way to center SEC titles and column-group headers). **No indentation** (`indent:1..4` for P&L/Balance Sheet hierarchy). |
| `fill` | `Option<#RRGGBB>` | Works cleanly for header shading and subtotal bands. **No text color (`fg:#RRGGBB`)** for Wall Street input/formula/cross-sheet conventions (blue inputs, black formulas, green links). |
| Borders / Underlines | *None* | **No single underline** (subtotals: Gross Profit, EBITDA) and **no double accounting underline** (final totals: Net Income, Total Assets, Total L&E). |

---

## 2. SEC & Institutional Formatting Spec (What to Build Next)

Real SEC 10-K/10-Q Income Statements, Balance Sheets, and IB/FP&A models rely on a **small, disciplined set of formatting primitives**—all of which fit naturally into Hemogrid's interned `Style` table and coalesced `.hemo 1` `format <Range> <token>` declarations with zero binary bloat:

### A. Number & Date Formats (`NumberFormat`)
1. **Thousands separators everywhere in formatted numbers:**
   - `number` / `number:<d>` → `1,234,567` / `1,234,567.89` (with optional commas enabled by default for `number` and `currency`, keeping `general` raw).
2. **Accounting format (`accounting` / `accounting:<d>`):**
   - Positive: `$1,234.00` (or `1,234` for `accounting:0`, matching SEC *"in thousands"* tables where `$` appears only on the first row and final total).
   - Negative: **parentheses** `($1,234.00)` / `(1,234)` — the universal SEC & GAAP standard.
   - Zero: dash `-` (cleaner than `$0.00` across dense schedules).
3. **Flexible Currency & Percent decimals:**
   - `currency` (default 2 decimals, `$1,234.56`, `($1,234.56)` or `-$1,234.56`) and `currency:0` (`$1,235`).
   - `percent` (default 1 or 2 decimals) and `percent:<d>` (e.g., `percent:1` → `12.5%` for margins/growth rates).
4. **Date display formats (`date:iso`, `date:us`, `date:my`):**
   - Renders 1900-epoch serial numbers cleanly (`2026-12-31`, `12/31/2026`, `Dec-26`) without changing the underlying numeric serial stored in `Value.Number`.

### B. Accounting Underlines & Subtotal Borders (No Full Border Soup Needed)
Analysts rarely need 14 decorative border styles; 99% of SEC & financial modeling uses **four semantic border presets**:
- `border:top` — thin top rule (above a subtotal or total)
- `border:bottom` — thin single bottom underline (below headers or intermediate line items)
- `border:subtotal` — thin top + thin bottom rule (Gross Profit, Operating Income, EBITDA)
- `border:total` — thin top + **double accounting bottom underline** (Net Income, Total Assets, Total L&E, Enterprise Value)

*(In the native UI, double underline renders two crisp 1pt horizontal strokes with a 2pt gap beneath the cell's text baseline—clean, readable, and trivial to draw in Blood's UI layer.)*

### C. `Center Across Selection` (Permanent Replacement for Merged Cells)
- **Why Merged Cells are EXCLUDED from Hemogrid:**
  - Merged cells break column selection, formula copy/paste, sorting, row/column insertion, and automated LLM/agent range reads. Every institutional modeling standard (Wall Street Prep, BIWS, FAST, SEC XBRL prep) explicitly bans merged cells.
- **How `align:center-across` works in Hemogrid (Clean, Sparse, Zero Structural Damage):**
  - Applied to a contiguous horizontal range on one row, e.g.:
    ```text
    A1: text "ACME CORPORATION"
    format A1:F1 align:center-across
    format A1:F1 bold
    ```
  - **Engine & CLI semantics:** Cell `A1` remains a normal cell at `A1`; `B1:F1` remain normal, independently addressable empty cells! No merged-cell table, no broken `A1:F1` selection, no broken `:col-insert`!
  - **UI rendering semantics:** When drawing row `r`, if cell `(r, c0)` has `align == CenterAcross` and non-empty text, and consecutive cells `(r, c0+1 .. c1)` also have `align == CenterAcross` and are empty, the renderer centers `(r, c0)`'s display text visually across the combined pixel width of columns `c0..=c1` (suppressing internal vertical gridlines inside that span).
  - **Result:** Exact SEC 3-line statement headers and multi-year column banners (`Actuals` over `B2:C2`, `Forecast` over `D2:H2`) with **zero structural complexity**.

### D. Hierarchy & Wall Street Visual Semantics
- **Indentation (`indent:<0..4>`):** Left-pads text labels by `12pt * level` (e.g., `Operating Expenses:` at `indent:0`, `Research & Development` / `SG&A` at `indent:1`, `Total Operating Expenses` at `indent:0` + `bold`).
- **Italic (`italic`):** For units *(in thousands)*, footnotes, and margin/growth memo lines (`% of Revenue`).
- **Text Color (`fg:#RRGGBB`):** Supports the universal Wall Street color convention:
  - Inputs: `#0000FF` (blue)
  - Formulas: default text color
  - Cross-sheet links: `#008000` (green)
  - Alerts/Checks: `#CC0000` (crimson)

---

## 3. Master Include vs. Exclude Feature Matrix (Product Scope)

To keep Hemogrid sharper, faster, and more reliable than legacy desktop spreadsheets—especially for AI agents—every proposed feature must pass the **Agent-First + Analyst-Value** filter:

### INCLUDE — High Analyst Value, Clean Semantics, Agent-Friendly

| Category | Features to Include | Why It Belongs in Hemogrid |
|---|---|---|
| **Financial Formatting** | Accounting format (commas, `(neg)`, `-` zero), `currency:<d>`, `percent:<d>`, `date:*`, `border:top/bottom/subtotal/total` (double underline), `align:center-across`, `indent:<0-4>`, `italic`, `fg:#RRGGBB` | Makes Hemogrid output look like an SEC 10-K / Wall Street model while staying 100% plain-text and range-coalesced. |
| **Navigation & Layout** | **Freeze Panes** (`:freeze B2`, `:freeze-rows 1`, `:freeze-cols 1`), Auto-fit column width (`:width-auto`), Negative-zero normalization (`-0.0 → 0.0` in `ROUND`/display) | Essential for day-to-day human review of 100+ row models; tiny, clean state. |
| **Core Analyst Functions** | Already have 48! Next high-ROI additions: `XIRR`, `XNPV`, `RATE`, `NPER`, `MAXIFS`, `MINIFS`, `TEXT`, `SUBSTITUTE`, `FIND`, `IFNA`, `ISBLANK`, `ISERROR`, `ISNUMBER`, `SQRT`, `LN`, `EXP`, `STDEV`, `MEDIAN`, `RANK` | Covers 99% of corporate finance, PE/IB, and FP&A formulas without bloat. |
| **Model Hygiene & Auditing** | Built-in **Trace Precedents / Dependents** UI overlay (powered by existing cross-sheet `inspect`/`explain`), **Model Check / Audit** panel (`hemo check` summary of all errors/checks), **Named Ranges / Constants** (e.g., `name WACC Assumptions!B12`) | Huge win for both analysts and agents—makes formulas self-documenting (`=FCF/(1+WACC)^5`). |
| **Data & Analytics (Stage 4)** | **Embedded DuckDB + Data Connectors** (CSV, Parquet, SQL, APIs) behind `src/effects/` with declarative query bindings in `.hemo` | Solves the 100k–10M raw row problem cleanly: `.hemo` stays small and diffable while DuckDB crushes raw aggregation. |
| **External Handoff (Stage 4+)** | **One-Way `.hemo → .xlsx` Export** (`hemo export-xlsx`) preserving formulas, computed values, and SEC formatting | Lets analysts build/audit in Hemogrid (with AI agents) and email a clean `.xlsx` deliverable to external CFOs/auditors. |
| **Sorting & Filtering** | Deterministic range `:sort <range> <col> [asc|desc]` (engine-level, undoable) | Core analyst workflow with clean command + CLI parity. |

### EXCLUDE — Legacy Anti-Patterns That Hurt Analysts & Agents

| Excluded Feature | Why Hemogrid Explicitly Excludes It | Hemogrid Alternative |
|---|---|---|
| **Merged Cells** | Breaks column selection, formula translation, sorting, structural inserts, and LLM range reasoning. Banned by institutional modeling standards. | **`align:center-across`** (identical visual result, zero grid corruption). |
| **Mouse / Ribbon / Drag-to-Resize** | Violates keyboard-only & command-parity invariants; hides features behind undocumented UI states. | Modal Vim navigation, `:` commands with completion, Formula Point Mode, keyboard menu bar. |
| **VBA / Macros / Embedded Scripting** | Security nightmare, opaque binary blobs, non-deterministic side effects, untestable by agents. | Headless `hemo` CLI + `--stdin` scripts + Git-versioned `.hemo` files + external Python/agent orchestration. |
| **Volatile Dynamic-Ref Functions (`INDIRECT`, `OFFSET`, `RAND`, `NOW`)** | Breaks static dependency graphs, destroys incremental recalculation, makes `inspect`/`explain` incomplete and non-deterministic. | `INDEX`/`MATCH`/`XLOOKUP` (non-volatile, statically traceable!) and explicit date inputs. |
| **Floating Shapes, ClipArt, WordArt, Embedded Images** | Non-tabular presentation clutter that bloats files and breaks plain-text diffs. | Clean native grid + external presentation tools if needed. |
| **Multi-Font Rich Text Inside One Cell** | Massive XML/style complexity with near-zero modeling value. | Cell-level `bold`, `italic`, `fg:#RRGGBB`, `indent`. |
| **Implicit Silent Coercion / Persisted Stale Caches** | #1 source of silent financial modeling bugs and `.xlsx` agent failures. | Explicit types in `.hemo 1`, loud diagnostics, and always-derived calculation. |
| **Complex 3D Charts / Pivot-Table XML Blobs** | Bloats workbooks and creates opaque state agents cannot reliably edit or verify. | Declarative DuckDB summary queries (Stage 4) + lightweight terminal/native sparklines or clean data export. |

---

## 4. Recommended Next Phases (Post-Phase 17)

1. **Phase 18 — SEC & Wall Street Financial Formatting (`P18A`–`P18C`):**
   - `P18A`: Extend `Style` / `NumberFormat` / `Alignment` (`accounting`, commas, `(neg)`, `date:*`, `border:top|bottom|subtotal|total`, `align:center-across`, `indent:<0-4>`, `italic`, `fg:#RRGGBB`) in `src/model/`, `src/engine/`, `src/codec/` with coalesced `.hemo 1` support.
   - `P18B`: Native UI rendering for double accounting underlines, Center Across Selection, indentation, italic, and semantic text color + `:freeze` panes.
   - `P18C`: SEC 10-K Income Statement golden fixture + WinApp visual screenshot E2E verification.
2. **Phase 19 — Embedded DuckDB & Data Connectors (Stage 4):**
   - Declarative query bindings in `.hemo` + DuckDB provider behind `src/effects/` to query 100k–10M row Parquet/CSV/SQL tables into bounded sheet ranges.
3. **Phase 20 — One-Way `.hemo → .xlsx` Deliverable Export:**
   - Export formatted `.hemo` financial models (with formulas, values, accounting formats, borders, and Center Across Selection) to `.xlsx` for external stakeholders.
