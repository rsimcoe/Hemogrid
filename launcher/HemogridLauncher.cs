using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

[assembly: AssemblyTitle("Hemogrid")]
[assembly: AssemblyProduct("Hemogrid")]
[assembly: AssemblyDescription("Hemogrid Keyboard-First Spreadsheet")]
[assembly: AssemblyVersion("1.0.0.0")]
[assembly: AssemblyFileVersion("1.0.0.0")]

namespace HemogridLauncher
{
    internal static class Program
    {
        [STAThread]
        private static int Main(string[] args)
        {
            string baseDir = AppDomain.CurrentDomain.BaseDirectory;
            string hemoPath = Path.Combine(baseDir, "hemo.exe");

            if (!File.Exists(hemoPath))
            {
                MessageBox.Show(
                    "hemo.exe was not found next to Hemogrid.exe.\r\n\r\nRun scripts\\build-windows.ps1 from the repository root to build it.",
                    "Hemogrid",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error);
                return 1;
            }

            string arguments;
            string workingDirectory = Environment.CurrentDirectory;
            if (args.Length == 0)
            {
                arguments = "ui";
            }
            else
            {
                string targetPath = Path.GetFullPath(args[0]);
                arguments = "ui " + QuoteArg(targetPath);
                if (File.Exists(targetPath))
                {
                    string dir = Path.GetDirectoryName(targetPath);
                    if (!string.IsNullOrEmpty(dir))
                    {
                        workingDirectory = dir;
                    }
                }
            }

            try
            {
                ProcessStartInfo info = new ProcessStartInfo(hemoPath, arguments);
                info.UseShellExecute = false;
                info.CreateNoWindow = true;
                info.WindowStyle = ProcessWindowStyle.Hidden;
                info.WorkingDirectory = workingDirectory;
                using (Process child = Process.Start(info))
                {
                    if (child == null)
                    {
                        return 1;
                    }

                    IntPtr hBig = IntPtr.Zero;
                    IntPtr hSmall = IntPtr.Zero;
                    try
                    {
                        IntPtr hwnd = WaitForHemogridWindow(child, 8000);
                        if (hwnd != IntPtr.Zero)
                        {
                            string selfPath = Assembly.GetExecutingAssembly().Location;
                            IntPtr[] largeIcons = new IntPtr[1];
                            IntPtr[] smallIcons = new IntPtr[1];
                            uint count = ExtractIconEx(selfPath, 0, largeIcons, smallIcons, 1);
                            if (count > 0)
                            {
                                hBig = largeIcons[0];
                                hSmall = smallIcons[0];
                                if (hBig != IntPtr.Zero)
                                {
                                    SendMessage(hwnd, WM_SETICON, new IntPtr(ICON_BIG), hBig);
                                }
                                if (hSmall != IntPtr.Zero)
                                {
                                    SendMessage(hwnd, WM_SETICON, new IntPtr(ICON_SMALL), hSmall);
                                    SendMessage(hwnd, WM_SETICON, new IntPtr(ICON_SMALL2), hSmall);
                                }
                            }
                        }

                        // Keep the launcher alive while hemo.exe runs so the HICON handles
                        // assigned via WM_SETICON remain valid for the window and taskbar.
                        child.WaitForExit();
                        return child.ExitCode;
                    }
                    finally
                    {
                        if (hBig != IntPtr.Zero) { DestroyIcon(hBig); }
                        if (hSmall != IntPtr.Zero) { DestroyIcon(hSmall); }
                    }
                }
            }
            catch (Exception ex)
            {
                MessageBox.Show(
                    "Could not launch hemo.exe:\r\n" + ex.Message,
                    "Hemogrid",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error);
                return 1;
            }
        }

        private const uint WM_SETICON = 0x0080;
        private const int ICON_SMALL = 0;
        private const int ICON_BIG = 1;
        private const int ICON_SMALL2 = 2;

        private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

        [DllImport("user32.dll")]
        private static extern bool EnumWindows(EnumWindowsProc enumProc, IntPtr lParam);

        [DllImport("user32.dll")]
        private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);

        [DllImport("user32.dll")]
        private static extern bool IsWindowVisible(IntPtr hWnd);

        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        private static extern IntPtr SendMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);

        [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
        private static extern uint ExtractIconEx(string lpszFile, int nIconIndex, IntPtr[] phiconLarge, IntPtr[] phiconSmall, uint nIcons);

        [DllImport("user32.dll")]
        private static extern bool DestroyIcon(IntPtr hIcon);

        private static IntPtr FindHemogridWindow(uint targetPid)
        {
            IntPtr found = IntPtr.Zero;
            EnumWindows(delegate(IntPtr hWnd, IntPtr lParam)
            {
                uint pid;
                GetWindowThreadProcessId(hWnd, out pid);
                if (pid != targetPid || !IsWindowVisible(hWnd))
                {
                    return true;
                }
                StringBuilder sb = new StringBuilder(256);
                int len = GetWindowText(hWnd, sb, sb.Capacity);
                if (len > 0)
                {
                    string title = sb.ToString();
                    if (string.Equals(title, "Hemogrid", StringComparison.Ordinal) ||
                        title.StartsWith("Hemogrid - ", StringComparison.Ordinal))
                    {
                        found = hWnd;
                        return false;
                    }
                }
                return true;
            }, IntPtr.Zero);
            return found;
        }

        private static IntPtr WaitForHemogridWindow(Process child, int timeoutMs)
        {
            uint pid = (uint)child.Id;
            DateTime deadline = DateTime.UtcNow.AddMilliseconds(timeoutMs);
            while (DateTime.UtcNow < deadline)
            {
                if (child.HasExited)
                {
                    return IntPtr.Zero;
                }
                IntPtr hwnd = FindHemogridWindow(pid);
                if (hwnd != IntPtr.Zero)
                {
                    return hwnd;
                }
                Thread.Sleep(25);
            }
            return IntPtr.Zero;
        }

        private static string QuoteArg(string arg)
        {
            if (arg == null || arg.Length == 0)
            {
                return "\"\"";
            }

            bool needsQuotes = false;
            for (int i = 0; i < arg.Length; i++)
            {
                char c = arg[i];
                if (c == ' ' || c == '\t' || c == '\n' || c == '\v' || c == '"')
                {
                    needsQuotes = true;
                    break;
                }
            }
            if (!needsQuotes)
            {
                return arg;
            }

            StringBuilder sb = new StringBuilder();
            sb.Append('"');
            int backslashes = 0;
            for (int i = 0; i < arg.Length; i++)
            {
                char c = arg[i];
                if (c == '\\')
                {
                    backslashes++;
                }
                else if (c == '"')
                {
                    sb.Append('\\', backslashes * 2 + 1);
                    sb.Append('"');
                    backslashes = 0;
                }
                else
                {
                    if (backslashes > 0)
                    {
                        sb.Append('\\', backslashes);
                        backslashes = 0;
                    }
                    sb.Append(c);
                }
            }
            if (backslashes > 0)
            {
                sb.Append('\\', backslashes * 2);
            }
            sb.Append('"');
            return sb.ToString();
        }
    }
}
