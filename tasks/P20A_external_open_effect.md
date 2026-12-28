# Task P20A: `effects.ExternalOpen` Service & Windows Browser/File Launcher

## Objective
Add a clean, mockable `effects.ExternalOpen` service behind the `src/effects/` boundary so the native UI can open local HTML reference guides (`shortcuts.html`, `functions.html`) in the user's default browser when invoked from the Help drawer, Help menu, or `:docs` command (wired in Tasks `P20B` and `P20C`).

Keeping host process invocation inside `src/effects/` preserves Hemogrid's purity invariant (`AGENTS.md` Rule 4): `src/commands/`, `src/ui/state/`, and `src/engine/` remain 100% pure, and automated tests use `MockExternalOpen` with zero real browser windows opened.

## Prerequisites
- Existing build and tests pass (`blood.exe check`, `blood.exe lint`, `blood.exe test`).
- Fully independent of `P20B` (can run in parallel with `P20B`).

## Allowed Files
- `src/effects/external.blood` (new file)
- `src/effects/mock.blood`
- `tests/effects_test.blood`
- `docs/PRODUCT_GUIDE.md`
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/eval/`, `src/codec/`, `src/engine/`, `src/commands/`, `src/cli/`, or `src/ui/`.

## Requirements

### 1. `ExternalOpen` Service (`src/effects/external.blood`)
Follow the exact structure and conventions of `src/effects/dialog.blood`:

- Define the service and free helper in `namespace effects`:
  ```blood
  pub service ExternalOpen default RealExternalOpen {
      /// Open a local file path (e.g. `shortcuts.html`) with the host OS
      /// default handler (default web browser for `.html`).
      /// Returns `Ok(())` on launch, or `Err(Diagnostic)` if the path is empty
      /// or the host launcher fails.
      fn open_path(path: str) -> Result<(), model.Diagnostic>
  }

  pub fn open_path(path: str) -> Result<(), model.Diagnostic> needs { ExternalOpen } {
      ExternalOpen.open_path(path)
  }
  ```
- **Pure PowerShell script builder (`pub fn build_windows_open_script(path: str) -> str`):**
  - Reuse `ps_single_quote(path)` from `src/effects/dialog.blood` so paths with spaces, apostrophes, or backslashes cannot inject PowerShell syntax.
  - Emit a self-contained PowerShell command string:
    ```powershell
    Start-Process -FilePath '<escaped_path>'
    ```
- **Pure candidate path resolver (`pub fn help_doc_candidates(filename: str, exe_dir: Option<str>) -> Vec<str>`):**
  - Returns ordered candidate paths to search for a bundled/local doc file:
    1. If `exe_dir` is `.Some(dir)` and `dir.len() > 0`: join `dir` + `"\\"` (avoiding double separator if `dir` already ends with `\\` or `/`) + `filename`.
    2. Always include `filename` itself (relative to current working directory) as fallback.
  - Pure string helper only — does not touch the filesystem directly.
- **Real Provider (`pub layer RealExternalOpen: ExternalOpen needs { std.sys.Process }`):**
  - If `path.len() == 0`, return `.Err(effect_diagnostic(E_IO, "Cannot open empty path", ""))`.
  - Build `std.sys.Command` for `"powershell.exe"` with args `["-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-Command", build_windows_open_script(path)]`.
  - Run via `std.sys.Process.run(cmd)` inside `try { ... } catch { ... }` matching `dialog.blood`:
    - Success -> `.Ok(())`
    - `std.sys.IoError` / `std.sys.Nonzero` -> `.Err(effect_diagnostic(E_IO, "Failed to open external document", path))`

### 2. Mock Provider (`src/effects/mock.blood`)
- Add `MockExternalOpen` state + layer following the exact pattern of `MockFileDialog` in `src/effects/mock.blood`:
  - Holds a queue of scripted `Result<(), model.Diagnostic>` responses (defaults to `.Ok(())` when queue is empty) and a log of `opened_paths: Vec<str>`.
  - Provide helper constructors/methods so `tests/effects_test.blood` and `tests/ui_native_test.blood` (in `P20C`) can script success/error responses and assert exact opened paths.

### 3. Product Guide Update (`docs/PRODUCT_GUIDE.md`)
- In §3.1 ("Keyboard only") or §4 ("Interaction model"), add one concise sentence noting that keyboard-invoked Help (`?`, Help menu, or `:docs`) may open local HTML reference guides (`shortcuts.html`, `functions.html`) in the system browser via an explicit host effect, without replacing the in-app keyboard reference.

### 4. Tests (`tests/effects_test.blood`)
- Test `build_windows_open_script` on:
  - Simple path (`shortcuts.html`) -> contains `Start-Process -FilePath 'shortcuts.html'`.
  - Path with spaces, backslashes, and single quotes (`C:\Users\O'Brien\My Docs\shortcuts.html`) -> single quotes doubled (`''`), backslashes preserved verbatim.
- Test `help_doc_candidates`:
  - With `.Some("C:\\App")` -> `["C:\\App\\shortcuts.html", "shortcuts.html"]`.
  - With `.Some("C:\\App\\")` -> no double backslash (`"C:\\App\\shortcuts.html"`).
  - With `.None` -> `["shortcuts.html"]`.
- Test `MockExternalOpen`:
  - Records every opened path in order.
  - Returns scripted `.Ok(())` and `.Err(...)` results in order, defaulting to `.Ok(())` once exhausted.
- Do **NOT** spawn a real browser window during `blood.exe test`.

### 5. Hygiene
- Strictly NO mouse/pointer handlers anywhere.
- Strictly NO `"Excel"` naming anywhere.
- No UI or engine dependencies inside `src/effects/`.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped)
- `blood.exe build cli.main -o hemo.exe` -> exit 0
- Append handoff entry to `HANDOFF_LOG.md`.
