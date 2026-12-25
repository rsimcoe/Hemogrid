# Task P12D: Keyboard `Ctrl+B` Explorer Browse in Command Mode & WinApp E2E

## Objective
Wire the `effects.FileDialog` service (Task `P12C`) into Command mode so pressing **`Ctrl+B`** on any file command (`:w `, `:w! `, `:e `, `:e! `, `:import `, `:export ` — including after `File -> Save As` or `File -> Open`) launches Windows Explorer's Save/Open dialog, populates the quoted path into the Command bar, and displays a visible `Ctrl+B: Browse` inline hint inside the Command bar.

Also add a WinApp E2E test (`tests/winapp/08_ux_alignment_and_command_bar.ps1`) verifying Phase 12 end-to-end and update `README.md`.

## Prerequisites
- Tasks `P12A`, `P12B`, and `P12C` completed.

## Allowed Files
- `src/ui/native/app.blood`
- `src/cli/main.blood`
- `tests/ui_native_test.blood`
- `tests/winapp/08_ux_alignment_and_command_bar.ps1` (new file)
- `README.md`
- `HANDOFF_LOG.md`

Do NOT modify `src/model/`, `src/formula/`, `src/deps/`, `src/eval/`, `src/codec/`, `src/engine/`, `src/commands/`, `src/effects/`, or `src/ui/state/`.

## Requirements

### 1. Command Browse Request Parser (`src/ui/native/app.blood`)
- Add a pure helper `pub fn command_browse_spec(buffer: str, current_file: Option<str>) -> Option<(str, effects.FileDialogRequest)>`:
  - Trim leading spaces from `buffer`, extract the first whitespace-delimited command token (`cmd`) and optional remainder (`arg`, trimmed).
  - Default path selection: if `arg` is non-empty (with surrounding `"..."` stripped if present), use `.Some(arg)`; else fall back to `current_file.clone()`.
  - Match `cmd`:
    - `"w"` -> `.Some(("w ", FileDialogRequest { kind: .Save, title: "Save Workbook As", default_path, filter_label: "Hemogrid Workbooks", filter_ext: "hemo" }))`
    - `"w!"` -> `.Some(("w! ", FileDialogRequest { kind: .Save, title: "Save Workbook As (Force)", default_path, filter_label: "Hemogrid Workbooks", filter_ext: "hemo" }))`
    - `"e"` -> `.Some(("e ", FileDialogRequest { kind: .Open, title: "Open Workbook", default_path, filter_label: "Hemogrid Workbooks", filter_ext: "hemo" }))`
    - `"e!"` -> `.Some(("e! ", FileDialogRequest { kind: .Open, title: "Open Workbook (Force)", default_path, filter_label: "Hemogrid Workbooks", filter_ext: "hemo" }))`
    - `"import"` -> `.Some(("import ", FileDialogRequest { kind: .Open, title: "Import CSV", default_path, filter_label: "CSV Files", filter_ext: "csv" }))`
    - `"export"` -> `.Some(("export ", FileDialogRequest { kind: .Save, title: "Export CSV", default_path, filter_label: "CSV Files", filter_ext: "csv" }))`
    - Any other command (`"sheet-new"`, `"gridlines"`, `""`, etc.) -> `.None`.

### 2. `Ctrl+B` Keybinding & Handler (`src/ui/native/app.blood` & `src/cli/main.blood`)
- In `bind_command_keys(mut v)`: bind `Ctrl+B` (`bind_char(mut v, 'b', primary, true, false, false)`).
- Update `on(...)` and `run_native(...)` capability rows to `needs { effects.FileSystem, effects.FileDialog }` (and `ui.WindowHost` on `run_native`).
- In `src/cli/main.blood`: add `effects.FileDialog` to `main()`'s `needs` row (defaulting to `RealFileDialog` alongside `RealFileSystem`).
- In `on(...)` when handling `.Key { key, ctrl, shift, alt }`:
  - When `!state.menu.open && state.ui.mode == .Command && ctrl && !shift && !alt` and `key == .Char('b')` (or `'B'`):
    - Call `command_browse_spec(state.ui.command_buffer, state.ui.session.path)`.
    - If `.Some((prefix, req))`:
      - Call `effects.pick_path(req)`:
        - `.Ok(.Some(selected))`:
          - Build `next_buf = prefix + quote_command_arg(selected)` (or bare `selected` if no spaces/quotes — using `quote_command_arg(selected)` unconditionally is safest for Windows paths with spaces and backslashes; verify `commands.parse_command_line` unescapes `\\` in quoted args first! If `quote_command_arg` already works in `AppState.open_initial`, reuse it directly!).
          - Set `state.ui.command_buffer = next_buf`, `state.ui.command_cursor = state.ui.command_buffer.len()`, clear `completion_candidates`/`completion_index`/`completion_start`/`completion_end`.
          - Set `state.ui.status_message = "Path selected; press Enter to run"`, `state.ui.status_level = .Info`.
        - `.Ok(.None)`:
          - Leave `command_buffer` unchanged.
          - Set `state.ui.status_message = "Browse cancelled"`, `state.ui.status_level = .Info`.
        - `.Err(d)`:
          - Set `state.ui.status_message = d.message`, `state.ui.status_level = .Error`.
      - Mark `menu_handled = true` so the key is not forwarded to `dispatch_host_key`.
    - If `.None`:
      - Set `state.ui.status_message = "Ctrl+B browse is available for :w, :e, :import, and :export"`, `state.ui.status_level = .Info` and mark `menu_handled = true`.

### 3. Inline Browse Hint in Command Bar (`src/ui/native/app.blood`)
- In `draw_command_bar`:
  - Check `command_browse_spec(cmd.field.value, frame.file_path).is_some()`.
  - When `true`, render a right-aligned decorative hint badge inside `COMMAND_BAR_KEY` (after `v.field`): `"Ctrl+B: Browse"` (muted `HEADER_PT` text on `color_surface()`, fixed/hug width) so that opening `File -> Save As` (`w `) or typing `:e ` immediately communicates the browse shortcut inside the text line.

### 4. Tests
- **`tests/ui_native_test.blood`:**
  - Unit-test `command_browse_spec` for `"w "`, `"w! foo.hemo"`, `"e "`, `"import "`, `"export "`, and non-file commands (`"gridlines"`, `"sheet-new"`, `""`).
  - End-to-end `on(...)` test using `effects.MockFileDialog`:
    1. Open `File -> Save As` (prefills `"w "`).
    2. Send `Ctrl+B` with `MockFileDialog` scripted to return `.Ok(.Some("C:\\Work\\My Budget.hemo"))`.
    3. Assert `state.ui.command_buffer` is updated with `"w "` + quoted path and `MockFileDialog` recorded a `.Save` request with `filter_ext == "hemo"`.
    4. Press `Enter` and verify the file is saved through `MockFileSystem` and `state.ui.session.dirty == false`.
    5. Test cancellation (`.Ok(.None)`) preserves the existing buffer and sets `"Browse cancelled"`.
- **`tests/winapp/08_ux_alignment_and_command_bar.ps1`:**
  - Auto-discovered by `tests/winapp/run_winapp_tests.ps1`. Keyboard-only, `try { ... } finally { Stop-HemoSession ... }`:
    1. Launch `hemo.exe ui` on a temp `.hemo` workbook.
    2. Enter `10` in `A1`, `25` in `A2`, `=SUM(A1:A2)` in `A3`, `=CONCAT("Hi ", "There")` in `B3`.
    3. Open `File -> Save As` (`Ctrl+F`, `Down`, `Down`, `Enter`), capture screenshot `08-command-bar-save-as.png` (showing inline `Command` + `:` + `w ` + `Ctrl+B: Browse` with zero overlap on row numbers and right-aligned `35` in `A3`), then press `Esc`.
    4. Run `:sheet-new Summary`, save (`:w`), quit (`:q`), and verify via `hemo.exe read` that `A3 == 35` and `B3 == "Hi There"`.

### 5. Documentation (`README.md`)
- Document `Ctrl+B` in Command mode for browsing file paths on `:w`, `:e`, `:import`, and `:export`.

### 6. Hygiene
- Strictly NO mouse/pointer handlers anywhere.
- Strictly NO `"Excel"` naming anywhere.
- No calculation, formula parsing, or number formatting logic in `src/ui/native/`.

## Verification & Acceptance Criteria
- `blood.exe check` -> `ok: check`
- `blood.exe lint` -> `ok: 0 lint findings`
- `blood.exe test` -> all existing + new tests pass (0 failed, 0 skipped)
- `blood.exe build cli.main -o hemo.exe` -> exit 0
- `powershell -ExecutionPolicy Bypass -File tests/winapp/run_winapp_tests.ps1 -Filter 08_ux_alignment_and_command_bar -CaptureScreenshots` (in visible PowerShell host) -> passes with 0 failures and 0 orphans.
- Full WinApp regression run: `powershell -ExecutionPolicy Bypass -File tests/winapp/run_winapp_tests.ps1` -> all tests (`01_smoke` through `08_ux_alignment_and_command_bar`) pass with 0 failures and 0 orphans.
- Append handoff entry to `HANDOFF_LOG.md`.
