# Task P10B: Windows Desktop Shortcuts, `.hemo` File Association & Launcher E2E Test

## Objective
Create a per-user (no admin required) Windows desktop installation script (`scripts/install-desktop.ps1`) that creates Start Menu & Desktop shortcuts and registers `.hemo` file associations for `Hemogrid.exe`, add an automated WinApp launcher E2E test (`tests/winapp/06_launcher.ps1`), and document the double-click workflow in `README.md`.

## Prerequisites
- Task `P10A` completed (`Hemogrid.exe`, `assets/hemogrid.ico`, and `scripts/build-windows.ps1` exist and work).

## Allowed Files
- `scripts/install-desktop.ps1`
- `tests/winapp/HemogridWinApp.psm1` (update `Assert-WinAppReady -Build` to also build `Hemogrid.exe` when `scripts/build-windows.ps1` exists)
- `tests/winapp/run_winapp_tests.ps1` (include `Hemogrid` alongside `hemo` in orphan-process detection)
- `tests/winapp/06_launcher.ps1`
- `README.md`
- `HANDOFF_LOG.md`

Do NOT modify `src/`, `launcher/`, or `scripts/build-windows.ps1`.

## Requirements

### 1. Per-User Desktop Installer (`scripts/install-desktop.ps1`)
- PowerShell 5.1 script that runs cleanly **without Administrator / UAC elevation** (touches only user folders and `HKCU`).
- Switches:
  - `-NoDesktop`: skip creating the Desktop shortcut.
  - `-NoFileAssoc`: skip registering `.hemo` file association.
  - `-Uninstall`: cleanly remove Start Menu shortcut, Desktop shortcut, and `HKCU` `.hemo` / `Hemogrid.Workbook` registry keys.
- **Install behavior:**
  1. Verifies `Hemogrid.exe` and `hemo.exe` exist in the repo root (or fails with a clear message telling the user to run `scripts/build-windows.ps1` first).
  2. Creates Start Menu shortcut `%APPDATA%\Microsoft\Windows\Start Menu\Programs\Hemogrid.lnk` using `WScript.Shell`:
     - `TargetPath` = full path to `Hemogrid.exe`
     - `WorkingDirectory` = repo root (or `%USERPROFILE%\Documents`)
     - `IconLocation` = `"<full path to Hemogrid.exe>,0"`
     - `Description` = `"Hemogrid Keyboard-First Spreadsheet"`
  3. Unless `-NoDesktop`, creates Desktop shortcut `%USERPROFILE%\Desktop\Hemogrid.lnk` with the same target and icon.
  4. Unless `-NoFileAssoc`, registers `.hemo` in `HKCU`:
     - `HKCU:\Software\Classes\.hemo` `(Default)` = `"Hemogrid.Workbook"`
     - `HKCU:\Software\Classes\Hemogrid.Workbook` `(Default)` = `"Hemogrid Workbook"`
     - `HKCU:\Software\Classes\Hemogrid.Workbook\DefaultIcon` `(Default)` = `"<full path to Hemogrid.exe>,0"`
     - `HKCU:\Software\Classes\Hemogrid.Workbook\shell\open\command` `(Default)` = `"\"<full path to Hemogrid.exe>\" \"%1\""`
  5. Calls Win32 `SHChangeNotify(0x08000000, 0x0000, IntPtr.Zero, IntPtr.Zero)` via `Add-Type` P/Invoke so Windows File Explorer refreshes `.hemo` icons immediately without restarting Explorer.
  6. Prints a concise summary of installed shortcuts and associations.

### 2. WinApp Runner Updates & Launcher E2E Test (`tests/winapp/`)
- **Runner & Harness Updates:**
  - In `tests/winapp/HemogridWinApp.psm1`: update `Assert-WinAppReady -Build` so when `scripts/build-windows.ps1` exists, `-Build` builds both `hemo.exe` and `Hemogrid.exe`.
  - In `tests/winapp/run_winapp_tests.ps1`: extend the pre/post orphan-process check to verify 0 orphan `hemo` AND 0 orphan `Hemogrid` processes.
- **Launcher WinApp E2E Test (`tests/winapp/06_launcher.ps1`):**
  - Auto-discovered by `tests/winapp/run_winapp_tests.ps1`. Using `HemogridWinApp.psm1` (strictly keyboard-only, clean `try { ... } finally { ... }` cleanup):
    1. **No-arg launch test:** Start `Hemogrid.exe` with no arguments. Wait for a `hemo.exe` process whose `MainWindowTitle -eq "Hemogrid"` (verify it launches the window cleanly with **no visible `ConsoleWindowClass`**). Send `:q` + `Enter`, verify `hemo.exe` exits cleanly with 0 orphans.
    2. **File-argument launch test (with spaces in path):** Create a temp directory containing a space (e.g., `hemo launcher test\budget.hemo`), seed a valid `.hemo` file, launch `Hemogrid.exe "<path>"`, wait for the `"Hemogrid"` window, edit `A1` (`i` -> `"Launched"` -> `Esc`), save (`:w`), quit (`:q`), and verify via `hemo.exe read` that `A1` is `"Launched"`.
    3. Verify `Hemogrid.exe` exits cleanly and leaves 0 orphan `hemo.exe` or `Hemogrid.exe` processes.

### 3. Documentation (`README.md`)
- Add a concise **Windows Desktop Launch & File Association** section explaining:
  - Building both `hemo.exe` and `Hemogrid.exe` with `powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1`.
  - Double-clicking `Hemogrid.exe` (no PowerShell window).
  - Installing Start Menu / Desktop shortcuts and `.hemo` double-click file association with `powershell -ExecutionPolicy Bypass -File scripts/install-desktop.ps1` (and `-Uninstall`).

### 4. Hygiene
- Strictly NO mouse/pointer handlers or `winapp ui click`.
- Strictly NO `"Excel"` naming anywhere.

## Verification & Acceptance Criteria
- `powershell -ExecutionPolicy Bypass -File tests/winapp/run_winapp_tests.ps1 -Filter 06_launcher` passes with 0 failures and 0 orphan processes.
- Full WinApp regression run: `powershell -ExecutionPolicy Bypass -File tests/winapp/run_winapp_tests.ps1 -Build` passes with 0 failures and 0 orphan `hemo`/`Hemogrid` processes.
- Test `scripts/install-desktop.ps1` and `scripts/install-desktop.ps1 -Uninstall` (verify both create and remove cleanly without errors).
- `blood.exe check`, `blood.exe lint`, and `blood.exe test` all pass.
- Append handoff entry to `HANDOFF_LOG.md`.
