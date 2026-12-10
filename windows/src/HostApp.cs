// "Take me there": which app a session runs in, and bringing it forward.
//
// The hook side (rick.exe --hook) walks up from its own parent to the nearest
// ancestor that owns a window you can see (Windows Terminal, VS Code, a
// console window) and keeps only that program's file name. Rick's side later
// finds the frontmost window of a program with that name and brings it
// forward. Never a path, a window title, or a command line.
//
// Kept free of WinForms and System.Drawing: the hook path uses it.

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;

namespace Rick
{
    internal static class HostApp
    {
        private const int MaxDepth = 10;

        // Ancestors that are never "where the session is".
        private static readonly string[] NotHosts = { "explorer.exe", "rick.exe", "svchost.exe", "services.exe", "wininit.exe" };

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct PROCESSENTRY32
        {
            public int dwSize;
            public int cntUsage;
            public int th32ProcessID;
            public IntPtr th32DefaultHeapID;
            public int th32ModuleID;
            public int cntThreads;
            public int th32ParentProcessID;
            public int pcPriClassBase;
            public int dwFlags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
            public string szExeFile;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct FLASHWINFO
        {
            public int cbSize;
            public IntPtr hwnd;
            public int dwFlags;
            public int uCount;
            public int dwTimeout;
        }

        private delegate bool EnumWindowsProc(IntPtr hwnd, IntPtr param);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern IntPtr CreateToolhelp32Snapshot(uint flags, int processId);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, EntryPoint = "Process32FirstW")]
        private static extern bool Process32First(IntPtr snapshot, ref PROCESSENTRY32 entry);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, EntryPoint = "Process32NextW")]
        private static extern bool Process32Next(IntPtr snapshot, ref PROCESSENTRY32 entry);

        [DllImport("kernel32.dll")]
        private static extern bool CloseHandle(IntPtr handle);

        [DllImport("kernel32.dll")]
        private static extern IntPtr OpenProcess(uint access, bool inherit, int processId);

        [DllImport("kernel32.dll")]
        private static extern bool GetProcessTimes(IntPtr process, out long creation, out long exit, out long kernel, out long user);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
        private static extern bool QueryFullProcessImageName(IntPtr process, int flags, System.Text.StringBuilder name, ref int size);

        [DllImport("kernel32.dll")]
        private static extern uint GetCurrentThreadId();

        [DllImport("user32.dll")]
        private static extern bool EnumWindows(EnumWindowsProc callback, IntPtr param);

        [DllImport("user32.dll")]
        private static extern bool IsWindowVisible(IntPtr hwnd);

        [DllImport("user32.dll")]
        private static extern bool IsIconic(IntPtr hwnd);

        [DllImport("user32.dll")]
        private static extern IntPtr GetWindow(IntPtr hwnd, uint command);

        [DllImport("user32.dll")]
        private static extern int GetWindowLong(IntPtr hwnd, int index);

        [DllImport("user32.dll")]
        private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out int processId);

        [DllImport("user32.dll")]
        private static extern bool ShowWindow(IntPtr hwnd, int command);

        [DllImport("user32.dll")]
        private static extern bool SetForegroundWindow(IntPtr hwnd);

        [DllImport("user32.dll")]
        public static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        private static extern bool BringWindowToTop(IntPtr hwnd);

        [DllImport("user32.dll")]
        private static extern bool AttachThreadInput(uint attach, uint attachTo, bool on);

        [DllImport("user32.dll")]
        private static extern bool FlashWindowEx(ref FLASHWINFO info);

        /// pid -> (parent pid, exe file name), from one snapshot.
        private static Dictionary<int, KeyValuePair<int, string>> Processes()
        {
            Dictionary<int, KeyValuePair<int, string>> all = new Dictionary<int, KeyValuePair<int, string>>();
            IntPtr snapshot = CreateToolhelp32Snapshot(0x2 /* TH32CS_SNAPPROCESS */, 0);
            if (snapshot == new IntPtr(-1) || snapshot == IntPtr.Zero) return all;
            try
            {
                PROCESSENTRY32 entry = new PROCESSENTRY32();
                entry.dwSize = Marshal.SizeOf(typeof(PROCESSENTRY32));
                if (!Process32First(snapshot, ref entry)) return all;
                do
                {
                    all[entry.th32ProcessID] = new KeyValuePair<int, string>(entry.th32ParentProcessID, entry.szExeFile ?? "");
                } while (Process32Next(snapshot, ref entry));
            }
            finally
            {
                CloseHandle(snapshot);
            }
            return all;
        }

        /// A window you'd find on the taskbar or in Alt+Tab: shown, not owned
        /// by another window, not a tool palette. Minimized counts.
        private static bool IsAppWindow(IntPtr hwnd)
        {
            if (!IsWindowVisible(hwnd)) return false;
            if (GetWindow(hwnd, 4 /* GW_OWNER */) != IntPtr.Zero) return false;
            int ex = GetWindowLong(hwnd, -20 /* GWL_EXSTYLE */);
            if ((ex & 0x80 /* WS_EX_TOOLWINDOW */) != 0 && (ex & 0x40000 /* WS_EX_APPWINDOW */) == 0) return false;
            return true;
        }

        /// App windows, frontmost first, with the process that owns each.
        private static List<KeyValuePair<IntPtr, int>> AppWindows()
        {
            List<KeyValuePair<IntPtr, int>> windows = new List<KeyValuePair<IntPtr, int>>();
            EnumWindowsProc callback = delegate(IntPtr hwnd, IntPtr param)
            {
                if (IsAppWindow(hwnd))
                {
                    int pid;
                    GetWindowThreadProcessId(hwnd, out pid);
                    if (pid != 0) windows.Add(new KeyValuePair<IntPtr, int>(hwnd, pid));
                }
                return true;
            };
            EnumWindows(callback, IntPtr.Zero);
            GC.KeepAlive(callback);
            return windows;
        }

        private static long CreatedAt(int pid)
        {
            IntPtr process = OpenProcess(0x1000 /* PROCESS_QUERY_LIMITED_INFORMATION */, false, pid);
            if (process == IntPtr.Zero) return 0;
            try
            {
                long creation, exit, kernel, user;
                return GetProcessTimes(process, out creation, out exit, out kernel, out user) ? creation : 0;
            }
            finally
            {
                CloseHandle(process);
            }
        }

        private static bool IsNotHost(string exe)
        {
            foreach (string name in NotHosts)
            {
                if (string.Equals(name, exe, StringComparison.OrdinalIgnoreCase)) return true;
            }
            return false;
        }

        /// The hook's side: the exe name of the nearest ancestor with a window,
        /// or null. RUBIN_TEST_HOST stands in for the walk in tests.
        public static string Find()
        {
            try
            {
                string forced = Environment.GetEnvironmentVariable("RUBIN_TEST_HOST");
                if (forced != null) return Session.ValidHost(forced);
                Dictionary<int, KeyValuePair<int, string>> processes = Processes();
                HashSet<int> windowed = new HashSet<int>();
                foreach (KeyValuePair<IntPtr, int> window in AppWindows()) windowed.Add(window.Value);

                int child = Process.GetCurrentProcess().Id;
                HashSet<int> visited = new HashSet<int>();
                KeyValuePair<int, string> self;
                if (!processes.TryGetValue(child, out self)) return null;
                int pid = self.Key;
                for (int depth = 0; depth < MaxDepth && pid > 4 && visited.Add(pid); depth++)
                {
                    KeyValuePair<int, string> entry;
                    if (!processes.TryGetValue(pid, out entry)) return null;
                    // A parent that started after its child is a reused PID:
                    // the real one is gone, and so is the trail.
                    long parentBorn = CreatedAt(pid), childBorn = CreatedAt(child);
                    if (parentBorn != 0 && childBorn != 0 && parentBorn > childBorn) return null;
                    if (windowed.Contains(pid) && !IsNotHost(entry.Value)) return Session.ValidHost(entry.Value);
                    child = pid;
                    pid = entry.Key;
                }
            }
            catch (Exception) { }
            return null;
        }

        /// Rick's side: the frontmost app window of a program with this exe
        /// name, or zero.
        public static IntPtr WindowOf(string exe)
        {
            if (string.IsNullOrEmpty(exe)) return IntPtr.Zero;
            try
            {
                Dictionary<int, KeyValuePair<int, string>> processes = Processes();
                int me = Process.GetCurrentProcess().Id;
                foreach (KeyValuePair<IntPtr, int> window in AppWindows())
                {
                    KeyValuePair<int, string> entry;
                    if (window.Value == me || !processes.TryGetValue(window.Value, out entry)) continue;
                    if (string.Equals(entry.Value, exe, StringComparison.OrdinalIgnoreCase)) return window.Key;
                }
            }
            catch (Exception) { }
            return IntPtr.Zero;
        }

        private static readonly Dictionary<string, string> names = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);

        /// "Windows Terminal" for WindowsTerminal.exe: the program's own
        /// description, from a running copy; else its name without ".exe".
        public static string FriendlyName(string exe, IntPtr window)
        {
            string name;
            if (names.TryGetValue(exe, out name)) return name;
            name = exe.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) ? exe.Substring(0, exe.Length - 4) : exe;
            try
            {
                int pid;
                if (window != IntPtr.Zero && GetWindowThreadProcessId(window, out pid) != 0 && pid != 0)
                {
                    IntPtr process = OpenProcess(0x1000, false, pid);
                    if (process != IntPtr.Zero)
                    {
                        try
                        {
                            System.Text.StringBuilder path = new System.Text.StringBuilder(1024);
                            int size = path.Capacity;
                            if (QueryFullProcessImageName(process, 0, path, ref size))
                            {
                                string description = FileVersionInfo.GetVersionInfo(path.ToString()).FileDescription;
                                if (!string.IsNullOrEmpty(description) && description.Trim().Length > 0 && description.Length <= 40)
                                    name = description.Trim();
                            }
                        }
                        finally
                        {
                            CloseHandle(process);
                        }
                    }
                }
            }
            catch (Exception) { }
            names[exe] = name;
            return name;
        }

        public enum Outcome { NotFound, Activated, Flashed }

        /// Restores it if minimized and brings it forward. Rick may do that
        /// right after your click; if Windows says no anyway, the window
        /// flashes on the taskbar instead.
        public static Outcome Activate(IntPtr hwnd)
        {
            if (hwnd == IntPtr.Zero) return Outcome.NotFound;
            try
            {
                if (IsIconic(hwnd)) ShowWindow(hwnd, 9 /* SW_RESTORE */);
                SetForegroundWindow(hwnd);
                if (GetForegroundWindow() == hwnd) return Outcome.Activated;

                IntPtr front = GetForegroundWindow();
                int unused;
                uint frontThread = front == IntPtr.Zero ? 0 : GetWindowThreadProcessId(front, out unused);
                uint mine = GetCurrentThreadId();
                if (frontThread != 0 && frontThread != mine && AttachThreadInput(mine, frontThread, true))
                {
                    try
                    {
                        BringWindowToTop(hwnd);
                        SetForegroundWindow(hwnd);
                    }
                    finally
                    {
                        AttachThreadInput(mine, frontThread, false);
                    }
                }
                if (GetForegroundWindow() == hwnd) return Outcome.Activated;

                FLASHWINFO flash = new FLASHWINFO();
                flash.cbSize = Marshal.SizeOf(typeof(FLASHWINFO));
                flash.hwnd = hwnd;
                flash.dwFlags = 0x3 /* FLASHW_ALL */ | 0xC /* FLASHW_TIMERNOFG */;
                FlashWindowEx(ref flash);
                return Outcome.Flashed;
            }
            catch (Exception)
            {
                return Outcome.NotFound;
            }
        }
    }
}
