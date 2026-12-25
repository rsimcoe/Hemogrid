# Task P12C: `effects.FileDialog` Service & Windows Explorer Path Picker

## Objective
Add a clean, mockable `effects.FileDialog` service behind the `src/effects/` boundary so the UI can launch Windows Explorer's native Save/Open file picker on an explicit keyboard shortcut (`Ctrl+B` in Command mode, wired in Task `P12D`) to help users pick a save or open path without guessing paths manually.

Keeping this behind `src/effects/` preserves Hemogrid's purity invariant (`AGENTS.md` Rule 4): all host process invocation stays inside `src/effects/`, and automated tests use `MockFileDialog` with zero OS dialog popups.

## Prerequisites
- Existing build and tests pass (`blood.exe check`, `blood.exe lint`, `blood.exe test`).
- Fully independent of `P12A` and `P12B` (can run in parallel).

## Allowed Files
- `src/effects/dialog.blood` (new file)
- `src/effects/mock.blood`
- `tests/effects_test.blood`
- `docs/PRODUCT_GUIDE.md`
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/eval/`, `src/codec/`, `src/engine/`, `src/commands/`, `src/cli/`, or `src/ui/`.

## Requirements

### 1. `FileDialog` Service (`src/effects/dialog.blood`)
- Define plain data types in `namespace effects`:
  ```blood
  @derive(Copy, Eq)
  pub enum FileDialogKind {
      Save
      Open
  }

  @derive(Eq)
  pub struct FileDialogRequest {
      pub kind: FileDialogKind
      pub title: str
      pub default_path: Option<str>
      pub filter_label: str
      pub filter_ext: str
  }
  ```
- Define the service with default host layer:
  ```blood
  pub service FileDialog default RealFileDialog {
      /// Open a native Explorer file picker. Returns `Ok(Some(path))` when the
      /// user confirms a path, `Ok(None)` when cancelled, or `Err(Diagnostic)`
      /// if the host dialog process could not be launched.
      fn pick_path(req: FileDialogRequest) -> Result<Option<str>, model.Diagnostic>
  }

  pub fn pick_path(req: FileDialogRequest) -> Result<Option<str>, model.Diagnostic> needs { FileDialog } {
      FileDialog.pick_path(req)
  }
  ```
- **Pure PowerShell script builder (`pub fn build_windows_dialog_script(req: FileDialogRequest) -> str`):**
  - Escape single quotes in all interpolated strings (`'` -> `''`) via a small pure helper `ps_single_quote(s: str) -> str` so file paths with spaces, apostrophes, or special characters cannot inject PowerShell syntax.
  - Emit a self-contained PowerShell script that:
    1. Loads `System.Windows.Forms` (`Add-Type -AssemblyName System.Windows.Forms`).
    2. Instantiates `System.Windows.Forms.SaveFileDialog` (for `.Save`) or `System.Windows.Forms.OpenFileDialog` (for `.Open`).
    3. Sets `$d.Title`, `$d.Filter = '<label> (*.<ext>)|*.<ext>|All files (*.*)|*.*'`, `$d.DefaultExt = '<ext>'`, `$d.AddExtension = $true`.
    4. If `req.default_path` is `.Some(p)` (non-empty): splits parent directory (if any and if `Test-Path $dir`) into `$d.InitialDirectory` and leaf filename into `$d.FileName`.
    5. Calls `$res = $d.ShowDialog()`; if `$res -eq [System.Windows.Forms.DialogResult]::OK`, writes `[Console]::Out.Write($d.FileName)`.
- **Real Provider (`pub layer RealFileDialog: FileDialog needs { std.sys.Process }`):**
  - Build a `std.sys.Command` for `"powershell.exe"` with args `["-NoProfile", "-NonInteractive", "-STA", "-Command", script]`.
  - Run via `std.sys.Process.run(cmd)` inside `try { ... } catch { ... }` (check exact Blood 0.0.19 `std.sys.Process` API used in `.blood/pkgs/` — note `std.sys.Output` has `stdout` bytes or string and `status`).
  - Trim trailing `\r` / `\n` from stdout:
    - If non-zero exit status -> `.Err(effect_diagnostic(E_IO, "File dialog failed", ""))`
    - If trimmed stdout is empty -> `.Ok(.None)` (user cancelled)
    - Otherwise -> `.Ok(.Some(trimmed))`

### 2. Mock Provider (`src/effects/mock.blood`)
- Add `MockFileDialog` state + layer (following the exact pattern of `MockFileSystem` / `MockClock` in `src/effects/mock.blood`):
  - Holds a queue of scripted `Result<Option<str>, model.Diagnostic>` responses and a log of received `Vec<FileDialogRequest>` requests.
  - If the queue is exhausted, returns `.Ok(.None)`.
  - Provide helper constructors/methods so `tests/effects_test.blood` and `tests/ui_native_test.blood` (in P12D) can script selected paths, cancellations, and errors deterministically.

### 3. Product Guide Revision (`docs/PRODUCT_GUIDE.md`)
- Update §3.1 ("Keyboard only") bullet 2 from:
  > File opening and saving use commands and paths, not native file dialogs.
  to:
  > File opening and saving use commands and paths as the primary interface (preserving headless CLI parity). An optional keyboard-invoked Explorer path picker (`Ctrl+B` in Command mode) may populate the command line path, but never replaces text-command file operations.

### 4. Tests (`tests/effects_test.blood`)
- Test `build_windows_dialog_script` for `.Save` and `.Open`, verifying:
  - `SaveFileDialog` vs `OpenFileDialog` selection.
  - Proper filter string (`Hemogrid Workbooks (*.hemo)|*.hemo|All files (*.*)|*.*`).
  - Safe single-quote escaping on paths containing `'`, spaces, and backslashes (e.g. `C:\Users\O'Brien\My Sheets\budget.hemo`).
- Test `MockFileDialog`:
  - Returns scripted `.Ok(.Some(path))`, `.Ok(.None)`, and `.Err(...)` in order.
  - Records each `FileDialogRequest` accurately.
- Do **NOT** spawn a real Windows GUI dialog during `blood.exe test`.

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
