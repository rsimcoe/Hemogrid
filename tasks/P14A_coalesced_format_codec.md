# Task P14A: Deterministic Range-Coalesced `format` Serialization in `.hemo 1`

## Objective
Update `codec.write_hemo` (`src/codec/codec.blood`) so canonical saves emit **deterministically coalesced range declarations** (e.g., `format B2:B25001 currency`) instead of expanding every formatted cell into an individual `format <A1> <token>` line.

Currently, formatting `B2:B25001 currency` writes 25,000 separate `format` lines—inflating `.hemo` file size, parse time, and LLM token count. Range coalescing is already 100% valid `.hemo 1` syntax (`format <A1|Range> <token>`), so no file-format version bump is required.

## Prerequisites
- Phase 13 (`P13A`–`P13D`) completed and verified (`blood.exe check`, `lint`, `test` all pass).

## Allowed Files
- `src/codec/codec.blood`
- `docs/CONTRACTS.md` (§2 Canonical Save Order — document deterministic range coalescing for `format` declarations)
- `tests/codec_test.blood`
- `tests/conformance/hemo_roundtrip_test.blood`
- `tests/property/codec_fuzz_test.blood`
- `tests/commands_test.blood` / `tests/cli_test.blood` / `tests/e2e/parity_test.blood` (ONLY if an existing exact-string canonical-save assertion expects per-cell `format` lines on contiguous cells; update minimally and flag in `HANDOFF_LOG.md`)
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/eval/`, `src/engine/`, `src/commands/`, `src/cli/`, or `src/ui/`.

## Requirements

### 1. Deterministic 2D Range Coalescing Algorithm (`src/codec/codec.blood`)
For each sheet in `write_hemo(wb)`:
- Keep the exact same canonical section order:
  1. `hemo 1`
  2. For each sheet: `sheet "<escaped>"`, blank line, sorted cell inputs, coalesced `format` declarations, sorted `width` declarations, sorted `height` declarations.
- For `format` declarations on a sheet:
  - Collect all cells with an explicit style entry in `sheet.styles` and decompose each cell's `Style` into its canonical property tokens (the exact same token spelling as today: `general`, `number`, `number:<d>`, `currency`, `percent`, `bold`, `align:left|center|right`, `fill:#RRGGBB`).
  - Preserve the existing explicit-default-style rule: if a cell has an entry in `sheet.styles` whose resolved style equals `Style.default()`, emit `general` so explicit default style entries still round-trip.
  - Group cells by **exact property token string** (e.g., `"currency"`, `"bold"`, `"align:right"`, `"fill:#FFEEAA"`).
  - For each property token group, run a **simple, 100% deterministic greedy 2D rectangle coalescer**:
    1. Sort the cell coordinates in the group by `(row, col)` ascending (deduplicated).
    2. Maintain a `visited: Set<model.CellAddr>` (or boolean mask over a sorted grid).
    3. Iterate coordinates in `(row, col)` order; for each unvisited `(r0, c0)`:
       - Expand horizontally right to `c1` as long as `(r0, c1 + 1)` is in the group and unvisited.
       - Expand vertically down to `r1` as long as **every** cell `(r1 + 1, c)` for `c` in `c0..=c1` is in the group and unvisited.
       - Mark all cells in `(r0..=r1, c0..=c1)` as visited.
       - Emit one record `(Range { start: (c0, r0), end: (c1, r1) }, token)`:
         - If `start == end`, format target as `<A1>` (e.g., `format B2 currency`).
         - Otherwise, format target as `<A1>:<A2>` (e.g., `format B2:B100 currency` or `format B2:D100 currency`).
  - Sort all emitted `(range, token)` lines deterministically by:
    1. `(range.start.row, range.start.col)` ascending
    2. `(range.end.row, range.end.col)` ascending
    3. Fixed property-category order (number format -> `bold` -> `align:*` -> `fill:*`), then token lexicographically.
- **Check round-trip & idempotence:**
  - `parse_hemo(write_hemo(wb)) == Ok(wb)` MUST hold for all valid workbooks (including single-cell formats, multi-property cells, overlapping ranges with different properties, holes in ranges, and multi-sheet workbooks).
  - `write_hemo(parse_hemo(write_hemo(wb))) == write_hemo(wb)` (strict idempotence).
  - Single-cell isolated formats produce byte-for-byte identical output to before (`format B2 currency`).

### 2. Performance Check on `parse_format_decl` (`src/codec/codec.blood`)
- Verify `parse_format_decl` handles coalesced ranges like `format B2:B25001 currency` cleanly without hitting artificial limits or slow O(N^2) loops during parse.

### 3. Update `docs/CONTRACTS.md` (§2 Canonical Save Order)
- Update bullet 4 of Canonical Save Order in `docs/CONTRACTS.md` to document that `format` declarations are coalesced per property token into minimal deterministic ranges (`<A1>` for single cells, `<A1>:<A2>` for contiguous rectangles) sorted by `(start.row, start.col, end.row, end.col, property_order)`.

### 4. Tests & File-Size Evaluation
- In `tests/codec_test.blood`:
  - Test vertical column coalescing (`B2:B100 currency` -> 1 line).
  - Test horizontal row coalescing (`A1:F1 bold` -> 1 line).
  - Test 2D rectangle coalescing (`B2:D5 currency` -> 1 line) and L-shape / hole splitting (deterministic minimal rectangles + exact round-trip).
  - Test multi-property cells where `currency` covers `B2:B10` and `bold` covers only `B10` (`format B2:B10 currency` + `format B10 bold`, exact round-trip).
- In `tests/conformance/hemo_roundtrip_test.blood` & `tests/property/codec_fuzz_test.blood`:
  - Verify all existing + new round-trip and fuzz tests pass.
- **File-size & benchmark evaluation:**
  - Rebuild release `hemo.exe` (`scripts/build-windows.ps1 -Release`).
  - Run `hemo.exe format` on a temp copy of `benchmarks/workbooks/w2_medium_model.hemo` and `w3_large_dataset.hemo`, and compare raw bytes, gzip bytes, and line count before vs. after `hemo format` (and verify `hemo.exe check` exits 0 on the coalesced files). Record the exact reduction in `HANDOFF_LOG.md`.

### 5. Hygiene
- Pure codec, zero host effects, no `"Excel"` naming, no mouse/pointer references.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped)
- `powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1 -Release` -> exit 0
- Record W2/W3 before/after `format` byte & line-count reduction in `HANDOFF_LOG.md`.
