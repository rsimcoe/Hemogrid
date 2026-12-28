# Task P18B: SEC & Wall Street Formatting Core Model, Engine Display, Coalesced Codec & Commands

## Objective
Extend Hemogrid's formatting model, engine display formatter, canonical `.hemo 1` codec, and command/CLI layer to support **SEC Regulation S-X and Wall Street institutional financial statement formatting**—without breaking any existing `Currency` / `Number(u8)` / `Percent` tests!

New formatting capabilities:
1. **Accounting & Comma Number Formats (with thousands commas, `(neg)` parentheses, `-` zero):**
   - `accounting` / `accounting:<0-255>` (default `2` decimals: `$1,234.56`, `($1,234.56)`, `-`; `accounting:0` -> `$1,235`, `($1,235)`, `-`)
   - `comma` / `comma:<0-255>` (default `2` decimals, no `$` symbol — ideal for SEC *"in thousands"* body rows: `1,234.56`, `(1,234.56)`, `-`; `comma:0` -> `1,235`, `(1,235)`, `-`)
   - `percent:<0-255>` (custom percent decimals, e.g., `percent:1` -> `12.5%`; bare `percent` stays 2 decimals `12.50%`)
2. **Date Display Formats (over 1900-epoch serial numbers):**
   - `date:iso` -> `2026-12-31`
   - `date:us` -> `12/31/2026`
   - `date:my` -> `Dec-26`
3. **Accounting Underlines & Subtotal Borders:**
   - `border:none`, `border:top`, `border:bottom`, `border:subtotal` (top thin + bottom thin), `border:total` (top thin + **double accounting bottom underline**)
4. **Center Across Selection (Permanent Replacement for Merged Cells):**
   - `align:center-across` (`Alignment.CenterAcross`)
5. **Hierarchy & Wall Street Visual Semantics:**
   - `italic` (`Style.italic: bool`)
   - `fg:#RRGGBB` (`Style.fg: Option<str>` — e.g., `#0000FF` inputs, `#008000` cross-sheet links)
   - `indent:<0-4>` (`Style.indent: u8`)

## Prerequisites
- Task `P18A` completed and verified (`blood.exe check`, `lint`, `test` all pass).

## Allowed Files
- `docs/CONTRACTS.md` (§1 `NumberFormat`/`Alignment`/`BorderPreset`/`Style`; §2 `format` grammar tokens; §3/§4 `style_json` & `format_tokens`)
- `src/model/core.blood`
- `src/engine/engine.blood`
- `src/codec/codec.blood`
- `src/commands/commands.blood`
- `src/cli/main.blood` (update `format_tokens` in `capabilities` to include all new tokens)
- `tests/model_test.blood`
- `tests/engine_test.blood`
- `tests/codec_test.blood`
- `tests/commands_test.blood`
- `tests/cli_test.blood`
- `tests/conformance/hemo_roundtrip_test.blood`
- `tests/property/codec_fuzz_test.blood`
- `tests/ui_state_test.blood` / `tests/ui_native_test.blood` / `src/ui/native/app.blood` (ONLY minimal compile-only match arms for `Alignment.CenterAcross` if Blood requires exhaustive matches on `Alignment` or `Style` literals; full UI rendering is done in `P18C`!)
- `HANDOFF_LOG.md`

Do NOT modify `src/formula/`, `src/deps/`, `src/eval/`, or `src/effects/`.

## Requirements

### 1. Core Model (`src/model/core.blood` & `docs/CONTRACTS.md`)
- Keep existing `NumberFormat` variants (`General`, `Number(u8)`, `Currency`, `Percent`) with **100% unchanged display behavior** so all existing tests stay green, and add:
  ```blood
  @derive(Copy, Eq, Hash)
  pub enum NumberFormat {
      General
      Number(u8)
      Currency
      Percent
      PercentDec(u8)
      Accounting(u8)
      Comma(u8)
      DateIso
      DateUs
      DateMy
  }

  @derive(Copy, Eq, Hash)
  pub enum Alignment {
      Auto
      Left
      Center
      Right
      CenterAcross
  }

  @derive(Copy, Eq, Hash)
  pub enum BorderPreset {
      None
      Top
      Bottom
      Subtotal
      Total
  }

  @derive(Eq, Hash)
  pub struct Style {
      pub num_fmt: NumberFormat
      pub bold: bool
      pub italic: bool
      pub fg: Option<str>
      pub fill: Option<str>
      pub align: Alignment
      pub border: BorderPreset
      pub indent: u8
  }
  ```
- `Style.default()` sets `italic: false`, `fg: .None`, `border: .None`, `indent: 0` alongside existing defaults.

### 2. Engine Display Formatter & `FormatOp` (`src/engine/engine.blood`)
- Add `FormatOp` variants for all new tokens (`PercentDec(u8)`, `Accounting(u8)`, `Comma(u8)`, `DateIso`, `DateUs`, `DateMy`, `Italic`, `Fg(str)`, `Border(model.BorderPreset)`, `Indent(u8)`).
- Add a pure helper `insert_thousands_commas(int_digits: str) -> str` (e.g., `"1234567"` -> `"1,234,567"`).
- Implement exact `format_value` rules:
  - **Negative-zero normalization:** treat `-0.0` (or values whose rounded fixed-decimal representation is all zeros!) as `0.0` so `Accounting`/`Comma` displays `"-"` and never `"($0.00)"` or `"-0.00"`.
  - **`Accounting(d)`:**
    - If rounded magnitude is zero -> `"-"`
    - Positive -> `"$" + with_commas(abs, d)` (e.g. `"$1,234.56"`, `Accounting(0)` -> `"$1,235"`)
    - Negative -> `"($" + with_commas(abs, d) + ")"` (e.g. `"($1,234.56)"`)
  - **`Comma(d)`:**
    - If rounded magnitude is zero -> `"-"`
    - Positive -> `with_commas(abs, d)` (e.g. `"1,234.56"`, `Comma(0)` -> `"1,235"`)
    - Negative -> `"(" + with_commas(abs, d) + ")"` (e.g. `"(1,234.56)"`)
  - **`PercentDec(d)`:** same as `Percent` but with `d` decimal places (e.g., `0.125` with `PercentDec(1)` -> `"12.5%"`).
  - **`DateIso` / `DateUs` / `DateMy`:**
    - Convert 1900-epoch serial `trunc(n)` to `(year, month, day)` using the exact same Howard Hinnant / serial-60 epoch convention as `P15C` (`serial 46387` -> `2026-12-31`, `12/31/2026`, `Dec-26`). Negative or out-of-range serials (`< 0` or `> 2958465`) display `"#NUM!"`.
  - **`Currency` / `Number(d)` / `Percent` / `General`:** keep 100% backward-compatible with existing tests!

### 3. `.hemo 1` Codec & Deterministic Coalescing (`src/codec/codec.blood`)
- Accept all new format tokens in `parse_format_op`:
  - `accounting` (`Accounting(2)`), `accounting:<0-255>`
  - `comma` (`Comma(2)`), `comma:<0-255>`
  - `percent:<0-255>` (`PercentDec(d)`; note `percent` stays `Percent` so existing canonical output is unchanged!)
  - `date:iso`, `date:us`, `date:my`
  - `italic`
  - `fg:#RRGGBB` (same 6-hex-digit validation as `fill:#RRGGBB`)
  - `border:none`, `border:top`, `border:bottom`, `border:subtotal`, `border:total`
  - `align:center-across`
  - `indent:0` .. `indent:4` (reject `> 4` with `E_SYNTAX`)
- Emit all new properties through the existing P14A deterministic 2D rectangle coalescer in fixed property-category order:
  1. `num_fmt`
  2. `bold`
  3. `italic`
  4. `align:*`
  5. `indent:*`
  6. `border:*`
  7. `fg:*`
  8. `fill:*`
- Verify `parse_hemo(write_hemo(wb)) == Ok(wb)` and strict idempotence!

### 4. Commands & CLI (`src/commands/commands.blood`, `src/cli/main.blood`)
- Parse all new tokens in `:format` command and include them in `:format ` Tab completion candidates.
- Extend `style_json` additively with `"italic"`, `"fg"`, `"border"`, `"indent"` (keeping existing `"num_fmt"`, `"bold"`, `"fill"`, `"align"` intact so existing CLI tests stay green!).
- Update `format_tokens` in `hemo capabilities` (`src/cli/main.blood`).

### 5. Tests
- `tests/engine_test.blood`: test `Accounting(2)`, `Accounting(0)`, `Comma(2)`, `Comma(0)` (positive, negative parens, zero dash, `-0.0` dash, millions commas), `PercentDec(1)`, `DateIso`/`DateUs`/`DateMy` (`46387` -> `"2026-12-31"`, `"12/31/2026"`, `"Dec-26"`), `BorderPreset`, `Italic`, `Fg`, `Indent`, `CenterAcross`.
- `tests/codec_test.blood` & `tests/conformance/hemo_roundtrip_test.blood`: round-trip + 2D range coalescing for all new tokens (e.g., `format A1:F1 align:center-across`, `format B12:F12 border:total`, `format B2:F11 comma:0`).
- `tests/commands_test.blood` & `tests/cli_test.blood`: test `:format` with all new tokens, Tab completion, `style_json` fields, and `hemo capabilities` `format_tokens`.

### 6. Hygiene
- Pure model/engine/codec, zero host effects, no `"Excel"` naming, no mouse/pointer references.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped)
- `powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1 -Release` -> exit 0
- Append handoff entry to `HANDOFF_LOG.md`.
