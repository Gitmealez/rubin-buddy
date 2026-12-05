// Win32 declarations. Kept free of System.Drawing and WinForms types so the
// hook path (rick.exe --hook ...) never loads those assemblies.
//
// C# 5 only: this file is compiled on the user's PC by the csc.exe that ships
// with .NET Framework 4.x.

using System;
using System.Runtime.InteropServices;
using System.Text;

namespace Rick
{
    internal static class Native
    {
        [StructLayout(LayoutKind.Sequential)]
        public struct POINT
        {
            public int X;
            public int Y;
            public POINT(int x, int y) { X = x; Y = y; }
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct SIZE
        {
            public int CX;
            public int CY;
            public SIZE(int cx, int cy) { CX = cx; CY = cy; }
        }

        [StructLayout(LayoutKind.Sequential, Pack = 1)]
        public struct BLENDFUNCTION
        {
            public byte BlendOp;
            public byte BlendFlags;
            public byte SourceConstantAlpha;
            public byte AlphaFormat;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct BITMAPINFOHEADER
        {
            public int biSize;
            public int biWidth;
            public int biHeight;
            public short biPlanes;
            public short biBitCount;
            public int biCompression;
            public int biSizeImage;
            public int biXPelsPerMeter;
            public int biYPelsPerMeter;
            public int biClrUsed;
            public int biClrImportant;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct LASTINPUTINFO
        {
            public int cbSize;
            public uint dwTime;
        }

        public const int WS_EX_TOPMOST = 0x8;
        public const int WS_EX_TRANSPARENT = 0x20;
        public const int WS_EX_TOOLWINDOW = 0x80;
        public const int WS_EX_LAYERED = 0x80000;
        public const int WS_EX_NOACTIVATE = 0x08000000;
        public const int ULW_ALPHA = 2;
        public const uint SWP_NOSIZE = 0x1;
        public const uint SWP_NOMOVE = 0x2;
        public const uint SWP_NOACTIVATE = 0x10;
        public const int WM_DPICHANGED = 0x02E0;
        public const int WM_MOUSEACTIVATE = 0x0021;
        public const int MA_NOACTIVATE = 3;
        public const int MOVEFILE_REPLACE_EXISTING = 0x1;
        public const int MOVEFILE_WRITE_THROUGH = 0x8;
        public const int FILE_TYPE_PIPE = 3;
        public static readonly IntPtr HWND_TOPMOST = new IntPtr(-1);

        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool UpdateLayeredWindow(IntPtr hwnd, IntPtr hdcDst, ref POINT pptDst,
            ref SIZE psize, IntPtr hdcSrc, ref POINT pptSrc, int crKey, ref BLENDFUNCTION pblend, int dwFlags);

        [DllImport("user32.dll")]
        public static extern IntPtr GetDC(IntPtr hwnd);

        [DllImport("user32.dll")]
        public static extern int ReleaseDC(IntPtr hwnd, IntPtr hdc);

        [DllImport("gdi32.dll")]
        public static extern IntPtr CreateCompatibleDC(IntPtr hdc);

        [DllImport("gdi32.dll")]
        public static extern bool DeleteDC(IntPtr hdc);

        [DllImport("gdi32.dll")]
        public static extern IntPtr SelectObject(IntPtr hdc, IntPtr obj);

        [DllImport("gdi32.dll")]
        public static extern bool DeleteObject(IntPtr obj);

        [DllImport("gdi32.dll")]
        public static extern IntPtr CreateDIBSection(IntPtr hdc, ref BITMAPINFOHEADER bmi, uint usage,
            out IntPtr bits, IntPtr section, uint offset);

        [DllImport("user32.dll")]
        public static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int cx, int cy, uint flags);

        [DllImport("user32.dll")]
        public static extern IntPtr MonitorFromPoint(POINT pt, uint flags);

        [DllImport("shcore.dll")]
        public static extern int GetDpiForMonitor(IntPtr monitor, int type, out uint dpiX, out uint dpiY);

        [DllImport("user32.dll")]
        public static extern bool SetProcessDpiAwarenessContext(IntPtr value);

        [DllImport("shcore.dll")]
        public static extern int SetProcessDpiAwareness(int value);

        [DllImport("user32.dll")]
        public static extern bool SetProcessDPIAware();

        [DllImport("user32.dll")]
        public static extern bool SetForegroundWindow(IntPtr hwnd);

        [DllImport("user32.dll")]
        public static extern bool GetLastInputInfo(ref LASTINPUTINFO info);

        [DllImport("user32.dll")]
        public static extern bool SystemParametersInfo(uint action, uint param, ref bool value, uint winIni);

        [DllImport("user32.dll")]
        public static extern bool DestroyIcon(IntPtr icon);

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        public static extern bool MoveFileEx(string from, string to, int flags);

        [DllImport("kernel32.dll")]
        public static extern IntPtr GetStdHandle(int which);

        [DllImport("kernel32.dll")]
        public static extern bool AttachConsole(int processId);

        [DllImport("kernel32.dll")]
        public static extern int GetFileType(IntPtr handle);

        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern bool PeekNamedPipe(IntPtr pipe, byte[] buffer, int size, out int read,
            out int available, IntPtr left);

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        public static extern IntPtr CreateFile(string name, uint access, uint share, IntPtr security,
            uint disposition, uint flags, IntPtr template);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
        public static extern int GetShortPathName(string longPath, StringBuilder shortPath, int size);

        /// Per-monitor-v2 where Windows has it (10 1703+), then per-monitor,
        /// then system DPI. Must run before the first window exists.
        public static void MakeDpiAware()
        {
            try { if (SetProcessDpiAwarenessContext(new IntPtr(-4))) return; }
            catch (EntryPointNotFoundException) { }
            catch (DllNotFoundException) { }
            try { if (SetProcessDpiAwareness(2) == 0) return; }
            catch (EntryPointNotFoundException) { }
            catch (DllNotFoundException) { }
            try { SetProcessDPIAware(); }
            catch (Exception) { }
        }

        /// The effective DPI of the monitor nearest a point, in physical pixels.
        public static int DpiAt(int x, int y)
        {
            string forced = Environment.GetEnvironmentVariable("RUBIN_DPI");
            int fixedDpi;
            if (forced != null && int.TryParse(forced, out fixedDpi) && fixedDpi >= 48 && fixedDpi <= 960)
                return fixedDpi;
            try
            {
                IntPtr monitor = MonitorFromPoint(new POINT(x, y), 2 /* MONITOR_DEFAULTTONEAREST */);
                uint dx, dy;
                if (GetDpiForMonitor(monitor, 0, out dx, out dy) == 0 && dx > 0) return (int)dx;
            }
            catch (Exception) { }
            IntPtr screen = GetDC(IntPtr.Zero);
            try { return Math.Max(96, GetDeviceCaps(screen, 88 /* LOGPIXELSX */)); }
            finally { ReleaseDC(IntPtr.Zero, screen); }
        }

        [DllImport("gdi32.dll")]
        public static extern int GetDeviceCaps(IntPtr hdc, int index);

        /// Seconds since the last keyboard or mouse input anywhere in the session.
        public static double SecondsIdle()
        {
            LASTINPUTINFO info = new LASTINPUTINFO();
            info.cbSize = Marshal.SizeOf(typeof(LASTINPUTINFO));
            if (!GetLastInputInfo(ref info)) return 0;
            uint now = (uint)Environment.TickCount;
            return (now - info.dwTime) / 1000.0;
        }

        /// "Show animations in Windows" switched off: the Windows spelling of
        /// macOS Reduce Motion.
        public static bool ReduceMotion()
        {
            try
            {
                bool on = true;
                if (SystemParametersInfo(0x1042 /* SPI_GETCLIENTAREAANIMATION */, 0, ref on, 0)) return !on;
            }
            catch (Exception) { }
            return false;
        }

        /// os.replace: atomic rename over an existing file, retried briefly
        /// because a reader holding the target open can make it fail for a moment.
        public static bool ReplaceFile(string from, string to)
        {
            for (int i = 0; i < 50; i++)
            {
                if (MoveFileEx(from, to, MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) return true;
                System.Threading.Thread.Sleep(10);
            }
            return false;
        }
    }
}
