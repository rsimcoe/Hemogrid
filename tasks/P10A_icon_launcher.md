# Task P10A: Windows Icon Pipeline & `Hemogrid.exe` Double-Click GUI Launcher

## Objective
Create a deterministic Windows icon build pipeline from the approved `assets/hemogrid_source.jpg` icon and compile a lightweight, zero-dependency Windows GUI launcher (`Hemogrid.exe`) with the embedded icon so users can double-click Hemogrid directly without opening PowerShell or seeing a black console window, while keeping `hemo.exe`'s headless CLI contract 100% intact.

## Prerequisites
- Approved source icon exists at `assets/hemogrid_source.jpg`.

## Allowed Files
- `scripts/build-icon.ps1`
- `assets/hemogrid.png` (generated)
- `assets/hemogrid.ico` (generated)
- `launcher/HemogridLauncher.cs`
- `scripts/build-windows.ps1`
- `.gitignore` (add `Hemogrid.exe` if appropriate, consistent with `hemo.exe`)
- `HANDOFF_LOG.md`

Do NOT modify any files under `src/` or `docs/`.

## Requirements

### 1. Icon Pipeline (`scripts/build-icon.ps1`)
- Pure Windows PowerShell 5.1 using built-in `System.Drawing` (`Add-Type -AssemblyName System.Drawing`) — **no external pip/ImageMagick dependencies required**.
- Reads `assets/hemogrid_source.jpg`:
  1. Flood-fills / strips the outer white background around the dark rounded-square tile to transparent alpha (`A = 0`) cleanly (with smooth anti-aliased edge handling around the rounded corners, without affecting the interior dark grid or crimson droplet).
  2. Crops tightly to the non-transparent rounded-square icon bounding box (keeping a 1:1 square aspect ratio with minimal uniform padding, e.g., ~2–4%).
  3. Writes a crisp 256×256 RGBA PNG to `assets/hemogrid.png`.
  4. Generates a valid Windows multi-resolution `assets/hemogrid.ico` containing PNG-encoded frames at `16×16`, `32×32`, `48×48`, `64×64`, `128×128`, and `256×256` (standard Vista+ PNG-in-ICO directory format, `width=0`/`height=0` for 256).

### 2. Native Windows GUI Launcher (`launcher/HemogridLauncher.cs`)
- Small, clean C# source file targeting Windows built-in .NET Framework 4.x (`C:\WINDOWS\Microsoft.NET\Framework64\v4.0.30319\csc.exe`), compiled with:
  `/target:winexe /win32icon:assets\hemogrid.ico /optimize+ /out:Hemogrid.exe`
- **Behavior:**
  - Resolves `hemo.exe` in `AppDomain.CurrentDomain.BaseDirectory`.
  - If `hemo.exe` is missing, displays a clear native `MessageBox` (`"Hemogrid"`) explaining that `hemo.exe` was not found and to run `scripts\build-windows.ps1`.
  - Builds arguments for `hemo.exe`:
    - If `args.Length == 0`: `"ui"`
    - If `args.Length >= 1`: `"ui " + QuoteArg(args[0])` (properly quoting paths with spaces and trailing backslashes for Windows argv parsing).
  - Launches `hemo.exe` with `ProcessStartInfo`:
    - `UseShellExecute = false`
    - `CreateNoWindow = true`
    - `WindowStyle = ProcessWindowStyle.Hidden`
    - `WorkingDirectory = (args.Length >= 1 && File.Exists(args[0])) ? Path.GetDirectoryName(Path.GetFullPath(args[0])) : Environment.CurrentDirectory`
  - Does NOT wait/block unnecessarily or spawn any console window.
  - Include clean assembly metadata (`AssemblyTitle("Hemogrid")`, `AssemblyProduct("Hemogrid")`, `AssemblyDescription("Hemogrid Keyboard-First Spreadsheet")`).
  - Strictly NO `"Excel"` naming anywhere in comments, strings, or assembly attributes.

### 3. One-Command Windows Build Script (`scripts/build-windows.ps1`)
- PowerShell 5.1 script supporting optional `-SkipHemoBuild` and `-ForceIcon` switches:
  1. Unless `-SkipHemoBuild` is passed, locates `blood.exe` (PATH, repo root, `%USERPROFILE%\blood-win\blood.exe`, or `$env:BLOOD_EXE`) and runs `blood.exe build cli.main -o hemo.exe`.
  2. Runs `scripts/build-icon.ps1` if `assets/hemogrid.ico` is missing, older than `assets/hemogrid_source.jpg`, or `-ForceIcon` is set.
  3. Locates `csc.exe` (`$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe`, with fallback to `Framework\v4.0.30319\csc.exe`) and compiles `launcher/HemogridLauncher.cs` into `Hemogrid.exe` with `/target:winexe /win32icon:assets\hemogrid.ico`.
  4. Fails loudly with non-zero exit code if any step fails.

## Verification & Acceptance Criteria
- `powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1` exits `0` and produces `assets/hemogrid.png`, `assets/hemogrid.ico`, `hemo.exe`, and `Hemogrid.exe`.
- Verify `assets/hemogrid.ico` is non-empty, starts with ICO header bytes `00 00 01 00`, and contains 6 icon images (16..256).
- Verify `Hemogrid.exe` PE header subsystem is `2` (`IMAGE_SUBSYSTEM_WINDOWS_GUI`), not `3` (`CUI`).
- Verify existing Blood test suite still passes: `blood.exe check`, `blood.exe lint`, `blood.exe test`.
- Append handoff entry to `HANDOFF_LOG.md`.
