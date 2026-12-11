// The window he stands on: the foreground app's frontmost ordinary window,
// in physical pixels. Read from window handles alone (class, styles, true
// bounds from DWM, the owning process's exe name), never titles or contents.
//
// Foreground changes arrive at once through an out-of-context WinEvent hook;
// while he's on a window, a second hook scoped to that window's thread says
// when it moves, so he rides along instead of trailing behind a poll.

using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

namespace Rick
{
    /// Win32 for the desktop side, kept apart from Native.cs.
    internal static class DeskNative
    {
        [StructLayout(LayoutKind.Sequential)]
        public struct RECT
        {
            public int Left;
            public int Top;
            public int Right;
            public int Bottom;

            public Rectangle ToRectangle() { return Rectangle.FromLTRB(Left, Top, Right, Bottom); }
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct MONITORINFO
        {
            public int cbSize;
            public RECT rcMonitor;
            public RECT rcWork;
            public uint dwFlags;
        }

        public delegate void WinEventProc(IntPtr hook, uint eventType, IntPtr hwnd, int idObject, int idChild,
            uint thread, uint time);

        public const uint EVENT_SYSTEM_FOREGROUND = 0x0003;
        public const uint EVENT_OBJECT_LOCATIONCHANGE = 0x800B;
        public const uint WINEVENT_OUTOFCONTEXT = 0x0000;
        public const uint WINEVENT_SKIPOWNPROCESS = 0x0002;
        public const int GWL_STYLE = -16;
        public const int GWL_EXSTYLE = -20;
        public const int WS_CAPTION = 0x00C00000;
        public const int WS_EX_TOOLWINDOW = 0x80;
        public const int WS_EX_NOACTIVATE = 0x08000000;
        public const uint GW_HWNDNEXT = 2;
        public const int DWMWA_EXTENDED_FRAME_BOUNDS = 9;
        public const int DWMWA_CLOAKED = 14;
        public const uint MONITOR_DEFAULTTONULL = 0;
        public const uint MONITOR_DEFAULTTONEAREST = 2;
        public const uint PROCESS_QUERY_LIMITED_INFORMATION = 0x1000;
        public const uint SWP_NOSIZE = 0x1;
        public const uint SWP_NOMOVE = 0x2;
        public const uint SWP_NOZORDER = 0x4;
        public const uint SWP_NOACTIVATE = 0x10;
        public const int VK_LBUTTON = 0x01;

        [DllImport("user32.dll")]
        public static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        public static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint processId);

        [DllImport("user32.dll")]
        public static extern bool IsWindow(IntPtr hwnd);

        [DllImport("user32.dll")]
        public static extern bool IsWindowVisible(IntPtr hwnd);

        [DllImport("user32.dll")]
        public static extern bool IsIconic(IntPtr hwnd);

        [DllImport("user32.dll")]
        public static extern bool IsZoomed(IntPtr hwnd);

        [DllImport("user32.dll", EntryPoint = "GetWindowLongW")]
        public static extern int GetWindowLong(IntPtr hwnd, int index);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern int GetClassName(IntPtr hwnd, StringBuilder name, int size);

        [DllImport("user32.dll")]
        public static extern IntPtr GetWindow(IntPtr hwnd, uint command);

        [DllImport("user32.dll")]
        public static extern IntPtr GetTopWindow(IntPtr hwnd);

        [DllImport("user32.dll")]
        public static extern bool GetWindowRect(IntPtr hwnd, out RECT rect);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string className, string title);

        [DllImport("dwmapi.dll")]
        public static extern int DwmGetWindowAttribute(IntPtr hwnd, int attribute, out RECT value, int size);

        [DllImport("dwmapi.dll")]
        public static extern int DwmGetWindowAttribute(IntPtr hwnd, int attribute, out int value, int size);

        [DllImport("user32.dll")]
        public static extern IntPtr MonitorFromRect(ref RECT rect, uint flags);

        [DllImport("user32.dll")]
        public static extern IntPtr MonitorFromPoint(Native.POINT point, uint flags);

        [DllImport("user32.dll")]
        public static extern bool GetMonitorInfo(IntPtr monitor, ref MONITORINFO info);

        [DllImport("user32.dll")]
        public static extern uint GetDpiForWindow(IntPtr hwnd);

        [DllImport("user32.dll")]
        public static extern IntPtr SetWinEventHook(uint eventMin, uint eventMax, IntPtr module, WinEventProc proc,
            uint processId, uint threadId, uint flags);

        [DllImport("user32.dll")]
        public static extern bool UnhookWinEvent(IntPtr hook);

        [DllImport("user32.dll")]
        public static extern short GetAsyncKeyState(int key);

        [DllImport("user32.dll")]
        public static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int cx, int cy, uint flags);

        [DllImport("kernel32.dll")]
        public static extern IntPtr OpenProcess(uint access, bool inherit, uint processId);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
        public static extern bool QueryFullProcessImageName(IntPtr process, int flags, StringBuilder name, ref int size);

        [DllImport("kernel32.dll")]
        public static extern bool CloseHandle(IntPtr handle);

        [DllImport("kernel32.dll")]
        public static extern uint GetCurrentProcessId();

        /// The work area and full bounds of the monitor nearest a rectangle.
        public static bool MonitorAt(Rectangle rect, out Rectangle work, out Rectangle bounds)
        {
            RECT r = new RECT();
            r.Left = rect.Left;
            r.Top = rect.Top;
            r.Right = rect.Right;
            r.Bottom = rect.Bottom;
            MONITORINFO info = new MONITORINFO();
            info.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
            IntPtr monitor = MonitorFromRect(ref r, MONITOR_DEFAULTTONEAREST);
            if (monitor != IntPtr.Zero && GetMonitorInfo(monitor, ref info))
            {
                work = info.rcWork.ToRectangle();
                bounds = info.rcMonitor.ToRectangle();
                return true;
            }
            work = bounds = Rectangle.Empty;
            return false;
        }

        public static bool PointOnAMonitor(int x, int y)
        {
            return MonitorFromPoint(new Native.POINT(x, y), MONITOR_DEFAULTTONULL) != IntPtr.Zero;
        }

        public static bool LeftButtonDown()
        {
            return (GetAsyncKeyState(VK_LBUTTON) & 0x8000) != 0;
        }
    }

    /// What updatePerch found: stay put, go home, or stand on this window.
    internal struct PerchLook
    {
        public int Kind;
        public IntPtr Hwnd;
        public Rectangle Frame;
        public string App;
        /// Work area of the monitor nearest the window's top edge.
        public Rectangle Area;
        public bool TopOnScreen;
    }

    /// Exe names for process ids: "notepad.exe". Asked once per process.
    internal static class ProcessNames
    {
        private static readonly Dictionary<uint, string> names = new Dictionary<uint, string>();
        private static readonly Dictionary<uint, string> paths = new Dictionary<uint, string>();
        private static readonly StringBuilder buffer = new StringBuilder(1024);

        public static string Exe(uint pid)
        {
            string name;
            if (names.TryGetValue(pid, out name)) return name;
            string path = Path(pid);
            name = path == null ? "pid " + pid : System.IO.Path.GetFileName(path).ToLowerInvariant();
            if (names.Count > 512) { names.Clear(); paths.Clear(); }
            names[pid] = name;
            return name;
        }

        public static string Path(uint pid)
        {
            string path;
            if (paths.TryGetValue(pid, out path)) return path;
            path = null;
            IntPtr process = DeskNative.OpenProcess(DeskNative.PROCESS_QUERY_LIMITED_INFORMATION, false, pid);
            if (process != IntPtr.Zero)
            {
                try
                {
                    buffer.Length = 0;
                    int size = buffer.Capacity;
                    if (DeskNative.QueryFullProcessImageName(process, 0, buffer, ref size)) path = buffer.ToString();
                }
                finally
                {
                    DeskNative.CloseHandle(process);
                }
            }
            paths[pid] = path;
            return path;
        }
    }

    internal sealed class WindowWatch : IDisposable
    {
        public const int Keep = 0, None = 1, Window = 2;
        private const int Ordinary = 0, Desktop = 1, ShellUi = 2;

        /// Not a window to stand on: the desktop itself (he goes home)...
        private static readonly string[] DesktopClasses = { "Progman", "WorkerW" };
        /// ...and the shell's own surfaces, menus and switchers (he stays put).
        private static readonly string[] ShellClasses =
        {
            "Shell_TrayWnd", "Shell_SecondaryTrayWnd", "NotifyIconOverflowWindow",
            "TopLevelWindowForOverflowXamlIsland", "Windows.UI.Core.CoreWindow", "XamlExplorerHostIslandWindow",
            "MultitaskingViewFrame", "ForegroundStaging", "TaskSwitcherWnd", "#32768",
            "Shell_InputSwitchTopLevelWindow", "LauncherTipWnd", "DV2ControlHost", "tooltips_class32",
            "Shell_LightDismissOverlay", "SysShadow",
        };

        private readonly uint ownPid = DeskNative.GetCurrentProcessId();
        private readonly Dictionary<IntPtr, int> classKinds = new Dictionary<IntPtr, int>();
        private readonly StringBuilder classBuffer = new StringBuilder(256);
        private readonly DeskNative.WinEventProc foregroundProc;
        private readonly DeskNative.WinEventProc locationProc;
        private IntPtr foregroundHook;
        private IntPtr locationHook;
        private IntPtr following;
        private IntPtr lastOther;
        private static bool noDpiForWindow;

        /// Set by the hooks, cleared by whoever reads them.
        public bool ForegroundChanged;
        public bool FollowedMoved;

        public WindowWatch()
        {
            foregroundProc = OnForeground;
            locationProc = OnLocation;
        }

        public void Start()
        {
            if (foregroundHook != IntPtr.Zero) return;
            foregroundHook = DeskNative.SetWinEventHook(DeskNative.EVENT_SYSTEM_FOREGROUND,
                DeskNative.EVENT_SYSTEM_FOREGROUND, IntPtr.Zero, foregroundProc, 0, 0,
                DeskNative.WINEVENT_OUTOFCONTEXT | DeskNative.WINEVENT_SKIPOWNPROCESS);
            NoteForeground(DeskNative.GetForegroundWindow());
        }

        public void Dispose()
        {
            if (foregroundHook != IntPtr.Zero) DeskNative.UnhookWinEvent(foregroundHook);
            if (locationHook != IntPtr.Zero) DeskNative.UnhookWinEvent(locationHook);
            foregroundHook = locationHook = IntPtr.Zero;
        }

        private void OnForeground(IntPtr hook, uint eventType, IntPtr hwnd, int idObject, int idChild, uint thread, uint time)
        {
            ForegroundChanged = true;
            NoteForeground(hwnd);
        }

        private void OnLocation(IntPtr hook, uint eventType, IntPtr hwnd, int idObject, int idChild, uint thread, uint time)
        {
            if (hwnd == following && idObject == 0 && idChild == 0) FollowedMoved = true;
        }

        private void NoteForeground(IntPtr hwnd)
        {
            if (hwnd == IntPtr.Zero) return;
            uint pid;
            DeskNative.GetWindowThreadProcessId(hwnd, out pid);
            if (pid != ownPid) lastOther = hwnd;
        }

        /// Watch this window's moves (IntPtr.Zero: none). The hook is scoped
        /// to its thread, so the rest of the desktop costs nothing.
        public void Follow(IntPtr hwnd)
        {
            if (hwnd == following) return;
            if (locationHook != IntPtr.Zero)
            {
                DeskNative.UnhookWinEvent(locationHook);
                locationHook = IntPtr.Zero;
            }
            following = hwnd;
            FollowedMoved = false;
            if (hwnd == IntPtr.Zero || !DeskNative.IsWindow(hwnd)) return;
            uint pid;
            uint thread = DeskNative.GetWindowThreadProcessId(hwnd, out pid);
            if (thread == 0) return;
            locationHook = DeskNative.SetWinEventHook(DeskNative.EVENT_OBJECT_LOCATIONCHANGE,
                DeskNative.EVENT_OBJECT_LOCATIONCHANGE, IntPtr.Zero, locationProc, pid, thread,
                DeskNative.WINEVENT_OUTOFCONTEXT);
        }

        /// The foreground window, or with one of his own in front (his menu, a
        /// panel), the last one before it.
        private IntPtr Front(out uint pid)
        {
            IntPtr front = DeskNative.GetForegroundWindow();
            pid = 0;
            if (front == IntPtr.Zero) return IntPtr.Zero;
            DeskNative.GetWindowThreadProcessId(front, out pid);
            if (pid != ownPid)
            {
                lastOther = front;
                return front;
            }
            front = lastOther;
            if (front == IntPtr.Zero || !DeskNative.IsWindow(front)) return IntPtr.Zero;
            DeskNative.GetWindowThreadProcessId(front, out pid);
            return pid == ownPid ? IntPtr.Zero : front;
        }

        public void Look(ref PerchLook look)
        {
            look.Kind = Keep;
            look.Hwnd = IntPtr.Zero;
            look.App = null;
            uint pid;
            IntPtr front = Front(out pid);
            if (front == IntPtr.Zero) return;
            int kind = ClassKind(front);
            if (kind == Desktop)
            {
                look.Kind = None;
                return;
            }
            if (kind == ShellUi) return;
            Rectangle frame;
            IntPtr chosen = IntPtr.Zero;
            if (Suitable(front, out frame))
            {
                chosen = front;
            }
            else
            {
                // A dialog too small to stand on, a palette: the same app's
                // frontmost ordinary window, the way the Mac reads the list.
                IntPtr h = DeskNative.GetTopWindow(IntPtr.Zero);
                for (int n = 0; h != IntPtr.Zero && n < 1500; n++)
                {
                    uint owner;
                    DeskNative.GetWindowThreadProcessId(h, out owner);
                    if (owner == pid && h != front && ClassKind(h) == Ordinary && Suitable(h, out frame))
                    {
                        chosen = h;
                        break;
                    }
                    h = DeskNative.GetWindow(h, DeskNative.GW_HWNDNEXT);
                }
            }
            if (chosen == IntPtr.Zero) return;  // nothing of theirs to stand on: stay put
            if (IsFullscreen(chosen, frame)) return;  // a game or a slideshow is no place to stand
            look.Kind = Window;
            look.Hwnd = chosen;
            look.Frame = frame;
            look.App = AppName(chosen, pid);
            Rectangle work, bounds;
            DeskNative.MonitorAt(new Rectangle(frame.Left + frame.Width / 2, frame.Top, 1, 1), out work, out bounds);
            look.Area = work;
            look.TopOnScreen = DeskNative.PointOnAMonitor(frame.Left + frame.Width / 2, frame.Top + 1);
        }

        /// A fullscreen window in front (a game, a slideshow, a video): its
        /// monitor, so he can step out of the way there.
        public bool ForegroundFullscreen(out Rectangle monitor)
        {
            monitor = Rectangle.Empty;
            IntPtr front = DeskNative.GetForegroundWindow();
            if (front == IntPtr.Zero) return false;
            uint pid;
            DeskNative.GetWindowThreadProcessId(front, out pid);
            if (pid == ownPid || ClassKind(front) != Ordinary) return false;
            if (!DeskNative.IsWindowVisible(front) || DeskNative.IsIconic(front) || Cloaked(front)) return false;
            Rectangle frame;
            if (!Bounds(front, out frame) || !IsFullscreen(front, frame)) return false;
            Rectangle work;
            DeskNative.MonitorAt(frame, out work, out monitor);
            return true;
        }

        /// Covers its whole monitor, taskbar included, without being an
        /// ordinary maximized window (a maximized one with an auto-hiding
        /// taskbar covers it too, but keeps its title bar).
        private static bool IsFullscreen(IntPtr hwnd, Rectangle frame)
        {
            if (DeskNative.IsZoomed(hwnd)) return false;
            if ((DeskNative.GetWindowLong(hwnd, DeskNative.GWL_STYLE) & DeskNative.WS_CAPTION) == DeskNative.WS_CAPTION)
                return false;
            Rectangle work, monitor;
            if (!DeskNative.MonitorAt(frame, out work, out monitor)) return false;
            return frame.Left <= monitor.Left && frame.Top <= monitor.Top && frame.Right >= monitor.Right
                && frame.Bottom >= monitor.Bottom;
        }

        /// An ordinary top-level window he could stand on: shown, not
        /// minimized, not on another virtual desktop, not a tool window, and
        /// at least 200 x 120 DIPs (not a palette or a popup).
        private bool Suitable(IntPtr hwnd, out Rectangle frame)
        {
            frame = Rectangle.Empty;
            if (!DeskNative.IsWindowVisible(hwnd) || DeskNative.IsIconic(hwnd)) return false;
            int ex = DeskNative.GetWindowLong(hwnd, DeskNative.GWL_EXSTYLE);
            if ((ex & (DeskNative.WS_EX_TOOLWINDOW | DeskNative.WS_EX_NOACTIVATE)) != 0) return false;
            if (Cloaked(hwnd)) return false;
            if (!Bounds(hwnd, out frame)) return false;
            double scale = DpiFor(hwnd) / 96.0;
            return frame.Width >= 200 * scale && frame.Height >= 120 * scale;
        }

        private static bool Cloaked(IntPtr hwnd)
        {
            int cloaked;
            return DeskNative.DwmGetWindowAttribute(hwnd, DeskNative.DWMWA_CLOAKED, out cloaked, 4) == 0 && cloaked != 0;
        }

        /// The visible frame, without the invisible resize borders.
        public static bool Bounds(IntPtr hwnd, out Rectangle frame)
        {
            DeskNative.RECT r;
            if (DeskNative.DwmGetWindowAttribute(hwnd, DeskNative.DWMWA_EXTENDED_FRAME_BOUNDS, out r,
                    Marshal.SizeOf(typeof(DeskNative.RECT))) != 0
                && !DeskNative.GetWindowRect(hwnd, out r))
            {
                frame = Rectangle.Empty;
                return false;
            }
            frame = r.ToRectangle();
            return frame.Width > 0 && frame.Height > 0;
        }

        private static int DpiFor(IntPtr hwnd)
        {
            if (!noDpiForWindow)
            {
                try
                {
                    uint dpi = DeskNative.GetDpiForWindow(hwnd);
                    if (dpi > 0) return (int)dpi;
                }
                catch (EntryPointNotFoundException)
                {
                    noDpiForWindow = true;
                }
            }
            DeskNative.RECT r;
            if (!DeskNative.GetWindowRect(hwnd, out r)) return 96;
            return Native.DpiAt((r.Left + r.Right) / 2, (r.Top + r.Bottom) / 2);
        }

        private int ClassKind(IntPtr hwnd)
        {
            int kind;
            if (classKinds.TryGetValue(hwnd, out kind)) return kind;
            classBuffer.Length = 0;
            DeskNative.GetClassName(hwnd, classBuffer, classBuffer.Capacity);
            string name = classBuffer.ToString();
            kind = Array.IndexOf(DesktopClasses, name) >= 0 ? Desktop
                : Array.IndexOf(ShellClasses, name) >= 0 ? ShellUi : Ordinary;
            if (classKinds.Count > 1024) classKinds.Clear();
            classKinds[hwnd] = kind;
            return kind;
        }

        /// The app, by exe name. A Store app's frame belongs to
        /// ApplicationFrameHost; the app itself is the window inside it.
        private static string AppName(IntPtr hwnd, uint pid)
        {
            string exe = ProcessNames.Exe(pid);
            if (exe == "applicationframehost.exe")
            {
                IntPtr inner = DeskNative.FindWindowEx(hwnd, IntPtr.Zero, "Windows.UI.Core.CoreWindow", null);
                if (inner != IntPtr.Zero)
                {
                    uint innerPid;
                    DeskNative.GetWindowThreadProcessId(inner, out innerPid);
                    if (innerPid != 0 && innerPid != pid) return ProcessNames.Exe(innerPid);
                }
            }
            return exe;
        }
    }
}
