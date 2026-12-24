# Task P8A: WinApp CLI Setup, Preflight Spike & PowerShell UI Test Harness

## Objective
Install and verify Microsoft's Windows App Development CLI (`winapp`), verify live keyboard automation and UI inspection against `hemo.exe ui`, and build a reusable PowerShell test harness under `tests/winapp/` so all future Hemogrid features can be tested end-to-end in the real Windows window.

## Allowed Files
- `tests/winapp/HemogridWinApp.psm1`
- `tests/winapp/run_winapp_tests.ps1`
- `tests/winapp/01_smoke.ps1`
- `.gitignore` (only to ignore `tests/winapp/artifacts/`)
- `HANDOFF_LOG.md`

Do NOT modify `src/` or `tests/*.blood` in this task.

## Prerequisites & Setup
1. Check if `winapp` is installed (`Get-Command winapp`). If missing, install it via:
   ```powershell
   winget install Microsoft.winappcli --source winget
   ```
   Verify `winapp --version` and `winapp ui --help` work in a fresh shell (refresh `PATH` if needed).
2. Ensure `hemo.exe` is built up to date from the repository root:
   ```powershell
   blood.exe build cli.main -o hemo.exe
   ```

## Requirements
1. **Preflight Spike (Document Findings in `HANDOFF_LOG.md`):**
   - Launch `.\hemo.exe ui <temp.hemo>` and verify:
     - How `winapp ui` targets the Hemogrid window (window title `"Hemogrid"`, process name `hemo`, or HWND/PID).
     - What `winapp ui inspect` outputs for `hemo.exe`.
     - Which `winapp ui send-keys` transport (`--via send-input` vs `--via post-message`) reliably delivers:
       - Single characters and literal text (`--verbatim`),
       - Special keys (`enter`, `tab`, `escape`, `backspace`, arrows, `f10`),
       - Modifier chords (`ctrl+r`, `ctrl+f`, `ctrl+c`, `shift+enter`, `shift+tab`).
   - Record the verified transport and targeting flags in `HemogridWinApp.psm1` as defaults and note any quirks in `HANDOFF_LOG.md`.

2. **Reusable Harness Module (`tests/winapp/HemogridWinApp.psm1`):**
   - Plain, flat PowerShell 5.1-compatible functions (no external PowerShell modules required, no mouse/click wrappers — Hemogrid is strictly keyboard-only):
     - `Assert-WinAppReady`: verifies `winapp` is on `PATH`, `hemo.exe` exists (or builds it if `-Build` is passed), and fails loudly with clear instructions if missing.
     - `New-HemoTestWorkspace`: creates an isolated temp directory and optional seed `.hemo` file; returns paths.
     - `Start-HemoSession -FilePath <path> [-TimeoutMs 8000]`: launches `hemo.exe ui <path>`, waits until the `"Hemogrid"` window is ready and focusable, returns a session object (`Process`, `Pid`, `Hwnd`, `FilePath`, `ArtifactDir`).
     - `Stop-HemoSession -Session <obj>`: attempts graceful close if still running, then force-stops the process so no orphan `hemo.exe` processes are left behind. Always called in `finally`.
     - `Send-HemoKeys -Session <obj> -Keys <string> [-DelayMs 120]`: invokes `winapp ui send-keys` using the verified target and `--via` transport, checks exit code, and waits `DelayMs` for UI state settle.
     - `Send-HemoText -Session <obj> -Text <string> [-DelayMs 120]`: invokes `winapp ui send-keys --verbatim` for literal text/formulas so tokens like `enter` or `down` are not misinterpreted as control keys.
     - `Save-HemoScreenshot -Session <obj> -Name <string>`: invokes `winapp ui screenshot` into `tests/winapp/artifacts/<run>/<name>.png`.
     - `Get-HemoUiTree -Session <obj>`: invokes `winapp ui inspect` and returns stdout text.
     - `Invoke-HemoCli -Arguments <string[]>`: runs `.\hemo.exe` with the given arguments and returns `{ ExitCode, Stdout, Stderr, Json }`.
     - `Read-HemoRange -FilePath <path> -Range <string>`: calls `hemo.exe read <file> --range <range>` and returns parsed JSON cell map.
     - `Assert-HemoCell -FilePath <path> -Addr <string> [-InputText ...] [-Value ...] [-Display ...] [-ErrorCode ...]`: deterministic ground-truth assertion against saved `.hemo` state via `hemo.exe read`.
     - `Assert-HemoTrue -Condition <bool> -Message <string>`: simple assertion helper that throws on failure.

3. **Test Runner (`tests/winapp/run_winapp_tests.ps1`):**
   - Parameters: `-Filter <string>` (optional glob/substring to run one script), `-CaptureScreenshots` (switch), `-Build` (switch to run `blood.exe build cli.main -o hemo.exe` first).
   - Discovers `tests/winapp/[0-9][0-9]_*.ps1` in sorted order, runs each sequentially (desktop UI tests share focus), captures a screenshot automatically on failure, prints per-test pass/fail + duration, and exits `0` only if all tests pass (non-zero otherwise).

4. **Smoke Test (`tests/winapp/01_smoke.ps1`):**
   - Creates a fresh temp `.hemo` file (`hemo 1` + `sheet "Smoke"`).
   - Starts `hemo.exe ui <file>`.
   - Captures `Get-HemoUiTree` and asserts non-empty output containing `"Hemogrid"` (or verified window root).
   - Presses `i`, types `Hello Hemogrid` via `Send-HemoText`, presses `escape` (commit), presses `:` then `w` + `enter` (save), then `:` + `q` + `enter` (quit).
   - Verifies process exits cleanly (`ExitCode -eq 0`), `hemo.exe check <file>` succeeds, and `Assert-HemoCell` confirms `A1` has display `"Hello Hemogrid"`.

5. **Repo Hygiene:**
   - Add `tests/winapp/artifacts/` to `.gitignore`.
   - Zero mouse/pointer automation (`winapp ui click` must NOT be used).
   - Zero `"Excel"` naming anywhere in scripts, comments, or test names.

## Acceptance Criteria
- `winapp` CLI is installed and verified working on this machine.
- `powershell -ExecutionPolicy Bypass -File tests/winapp/run_winapp_tests.ps1 -Build` passes with 0 failures and leaves 0 orphan `hemo.exe` processes.
- Existing Blood tests remain untouched and green (`blood.exe check`, `blood.exe lint`, `blood.exe test`).
- Append handoff entry to `HANDOFF_LOG.md` including the verified `winapp ui` targeting flags, `--via` transport, and `winapp ui inspect` findings.
