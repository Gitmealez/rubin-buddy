// Per-pixel-alpha windows: topmost, no taskbar button, never steal focus.
// Content goes in through UpdateLayeredWindow with a premultiplied 32-bit DIB,
// so his outline's soft pixels blend with whatever is behind him, and fully
// transparent pixels let clicks through to the desktop.

using System;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace Rick
{
    internal sealed class LayeredForm : Form
    {
        private readonly bool clickThrough;
        public event EventHandler MonitorDpiChanged;

        public LayeredForm(bool clickThrough)
        {
            this.clickThrough = clickThrough;
            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar = false;
            StartPosition = FormStartPosition.Manual;
            Text = "Rick";
        }

        protected override CreateParams CreateParams
        {
            get
            {
                CreateParams cp = base.CreateParams;
                cp.ExStyle |= Native.WS_EX_LAYERED | Native.WS_EX_TOOLWINDOW | Native.WS_EX_TOPMOST | Native.WS_EX_NOACTIVATE;
                if (clickThrough) cp.ExStyle |= Native.WS_EX_TRANSPARENT;
                return cp;
            }
        }

        protected override bool ShowWithoutActivation
        {
            get { return true; }
        }

        protected override void WndProc(ref Message m)
        {
            if (m.Msg == Native.WM_MOUSEACTIVATE)
            {
                m.Result = new IntPtr(Native.MA_NOACTIVATE);
                return;
            }
            if (m.Msg == Native.WM_DPICHANGED)
            {
                // He sizes himself; just note that the monitor changed.
                EventHandler handler = MonitorDpiChanged;
                if (handler != null) handler(this, EventArgs.Empty);
                m.Result = IntPtr.Zero;
                return;
            }
            base.WndProc(ref m);
        }

        /// Puts straight-alpha ARGB pixels on screen at (x, y), at their size.
        public void Present(int[] argb, int width, int height, int x, int y)
        {
            IntPtr screen = Native.GetDC(IntPtr.Zero);
            IntPtr memory = Native.CreateCompatibleDC(screen);
            IntPtr bitmap = IntPtr.Zero;
            IntPtr previous = IntPtr.Zero;
            try
            {
                Native.BITMAPINFOHEADER header = new Native.BITMAPINFOHEADER();
                header.biSize = Marshal.SizeOf(typeof(Native.BITMAPINFOHEADER));
                header.biWidth = width;
                header.biHeight = -height;  // top-down
                header.biPlanes = 1;
                header.biBitCount = 32;
                IntPtr bits;
                bitmap = Native.CreateDIBSection(screen, ref header, 0, out bits, IntPtr.Zero, 0);
                if (bitmap == IntPtr.Zero) return;
                Marshal.Copy(Premultiply(argb), 0, bits, width * height);
                previous = Native.SelectObject(memory, bitmap);

                Native.POINT destination = new Native.POINT(x, y);
                Native.SIZE size = new Native.SIZE(width, height);
                Native.POINT origin = new Native.POINT(0, 0);
                Native.BLENDFUNCTION blend = new Native.BLENDFUNCTION();
                blend.BlendOp = 0;               // AC_SRC_OVER
                blend.SourceConstantAlpha = 255;
                blend.AlphaFormat = 1;           // AC_SRC_ALPHA
                Native.UpdateLayeredWindow(Handle, screen, ref destination, ref size, memory, ref origin, 0,
                    ref blend, Native.ULW_ALPHA);
            }
            finally
            {
                if (previous != IntPtr.Zero) Native.SelectObject(memory, previous);
                if (bitmap != IntPtr.Zero) Native.DeleteObject(bitmap);
                Native.DeleteDC(memory);
                Native.ReleaseDC(IntPtr.Zero, screen);
            }
        }

        public void MoveTo(int x, int y)
        {
            Native.SetWindowPos(Handle, Native.HWND_TOPMOST, x, y, 0, 0, Native.SWP_NOSIZE | Native.SWP_NOACTIVATE);
        }

        /// Other topmost windows come and go; stay above them without taking focus.
        public void KeepOnTop()
        {
            if (!IsHandleCreated) return;
            Native.SetWindowPos(Handle, Native.HWND_TOPMOST, 0, 0, 0, 0,
                Native.SWP_NOMOVE | Native.SWP_NOSIZE | Native.SWP_NOACTIVATE);
        }

        private static int[] Premultiply(int[] argb)
        {
            int[] result = new int[argb.Length];
            for (int i = 0; i < argb.Length; i++)
            {
                int c = argb[i];
                int a = (c >> 24) & 0xFF;
                if (a == 255) { result[i] = c; continue; }
                if (a == 0) continue;
                int r = ((c >> 16) & 0xFF) * a / 255;
                int g = ((c >> 8) & 0xFF) * a / 255;
                int b = (c & 0xFF) * a / 255;
                result[i] = (a << 24) | (r << 16) | (g << 8) | b;
            }
            return result;
        }
    }
}
