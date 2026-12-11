// The look shared by the 2.0 windows (companion panel, welcome, saved
// thoughts): the Mac's paper-and-ink palette in light and dark, fonts, a few
// drawing helpers, and the Win32 bits that give a window Windows 11's rounded
// corners, shadow and dark title bar.
//
// Everything is drawn by hand into a bitmap, the same way on screen and in
// rick.exe --render-panel, so a render shows exactly what you'd see.

using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Text;
using System.Runtime.InteropServices;
using System.Windows.Forms;
using Microsoft.Win32;

namespace Rick
{
    internal sealed class Theme
    {
        /// Claude orange: work in progress.
        public static readonly Color Working = Color.FromArgb(217, 120, 87);
        /// A warmer red for "needs you".
        public static readonly Color Waiting = Color.FromArgb(196, 71, 46);
        /// Done and ready to look at.
        public static readonly Color Ready = Color.FromArgb(84, 143, 97);
        public static readonly Color Paper = Color.FromArgb(0xF6, 0xF3, 0xEC);
        public static readonly Color Ink = Color.FromArgb(0x17, 0x12, 0x0F);

        public bool Dark;
        public Color Background;
        /// The paper his thoughts are written on.
        public Color Card;
        public Color Tile;
        public Color Track;
        public Color Rule;
        public Color Label;
        public Color Secondary;
        public Color Tertiary;
        public Color Indigo;

        public static Theme Light
        {
            get
            {
                Theme t = new Theme();
                t.Background = Color.FromArgb(0xEA, 0xEA, 0xEA);
                t.Card = Paper;
                t.Tile = Color.FromArgb(0xE0, 0xE0, 0xE0);
                t.Track = Color.FromArgb(0xDC, 0xDC, 0xDC);
                t.Rule = Color.FromArgb(0xD3, 0xD3, 0xD3);
                t.Label = Color.FromArgb(0x23, 0x23, 0x23);
                t.Secondary = Color.FromArgb(0x6E, 0x6E, 0x6E);
                t.Tertiary = Color.FromArgb(0x9A, 0x9A, 0x9A);
                t.Indigo = Color.FromArgb(88, 86, 214);
                return t;
            }
        }

        public static Theme DarkTheme
        {
            get
            {
                Theme t = new Theme();
                t.Dark = true;
                t.Background = Color.FromArgb(0x2C, 0x2C, 0x2C);
                t.Card = Color.FromArgb(0x2E, 0x2B, 0x29);
                t.Tile = Color.FromArgb(0x3B, 0x3B, 0x3B);
                t.Track = Color.FromArgb(0x38, 0x38, 0x38);
                t.Rule = Color.FromArgb(0x41, 0x41, 0x41);
                t.Label = Color.FromArgb(0xDF, 0xDF, 0xDF);
                t.Secondary = Color.FromArgb(0xA0, 0xA0, 0xA0);
                t.Tertiary = Color.FromArgb(0x70, 0x70, 0x70);
                t.Indigo = Color.FromArgb(124, 122, 240);
                return t;
            }
        }

        /// Windows' app mode (Settings > Personalization > Colors).
        public static Theme Current()
        {
            return AppsUseLightTheme() ? Light : DarkTheme;
        }

        public static bool AppsUseLightTheme()
        {
            try
            {
                using (RegistryKey key = Registry.CurrentUser.OpenSubKey(
                    "Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize"))
                {
                    object value = key == null ? null : key.GetValue("AppsUseLightTheme");
                    return !(value is int) || (int)value != 0;
                }
            }
            catch (Exception)
            {
                return true;
            }
        }

        public Color PhaseColor(string phase)
        {
            switch (phase)
            {
                case "waiting": return Waiting;
                case "working": return Working;
                case "ready": return Ready;
            }
            return Tertiary;
        }

        /// `top` at `alpha` over `under`, as one opaque colour (GDI text has no alpha).
        public static Color Over(Color top, double alpha, Color under)
        {
            alpha = Math.Max(0, Math.Min(1, alpha));
            return Color.FromArgb(
                (int)Math.Round(top.R * alpha + under.R * (1 - alpha)),
                (int)Math.Round(top.G * alpha + under.G * (1 - alpha)),
                (int)Math.Round(top.B * alpha + under.B * (1 - alpha)));
        }
    }

    /// Segoe UI (the Variable cut on Windows 11) for words, Georgia for his
    /// name and his thoughts, Segoe Fluent Icons (MDL2 on Windows 10) for icons.
    internal static class Fonts
    {
        private static HashSet<string> installed;
        private static readonly Dictionary<string, Font> cache = new Dictionary<string, Font>();

        private static bool Has(string family)
        {
            if (installed == null)
            {
                installed = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                try
                {
                    using (InstalledFontCollection fonts = new InstalledFontCollection())
                    {
                        foreach (FontFamily f in fonts.Families) installed.Add(f.Name);
                    }
                }
                catch (Exception) { }
            }
            return installed.Contains(family);
        }

        private static Font Get(string family, float pixels, FontStyle style)
        {
            string key = family + "|" + pixels.ToString("0.00") + "|" + (int)style;
            Font font;
            if (!cache.TryGetValue(key, out font))
            {
                font = new Font(family, Math.Max(1f, pixels), style, GraphicsUnit.Pixel);
                cache[key] = font;
            }
            return font;
        }

        /// Regular or semibold UI text, `size` in DIPs at `scale`.
        public static Font Ui(double size, bool semibold, double scale)
        {
            float px = (float)(size * scale);
            if (semibold)
            {
                if (Has("Segoe UI Variable Text Semibold")) return Get("Segoe UI Variable Text Semibold", px, FontStyle.Regular);
                if (Has("Segoe UI Semibold")) return Get("Segoe UI Semibold", px, FontStyle.Regular);
                return Get("Segoe UI", px, FontStyle.Bold);
            }
            if (Has("Segoe UI Variable Text")) return Get("Segoe UI Variable Text", px, FontStyle.Regular);
            return Get("Segoe UI", px, FontStyle.Regular);
        }

        public static Font Georgia(double size, double scale)
        {
            return Get(Has("Georgia") ? "Georgia" : "Segoe UI", (float)(size * scale), FontStyle.Regular);
        }

        public static Font Icons(double size, double scale)
        {
            string family = Has("Segoe Fluent Icons") ? "Segoe Fluent Icons" : "Segoe MDL2 Assets";
            return Get(family, (float)(size * scale), FontStyle.Regular);
        }
    }

    /// Glyphs from the icon font.
    internal static class Glyph
    {
        public const string Sun = "";
        public const string Moon = "";
        public const string Wind = "";
        public const string Photo = "";
        public const string OpenIn = "";
        public const string People = "";
        public const string Hand = "";
        public const string Chart = "";
        public const string Sparkle = "";
        public const string Copy = "";
        public const string Delete = "";
    }

    internal static class Draw
    {
        public const TextFormatFlags Line = TextFormatFlags.NoPadding | TextFormatFlags.SingleLine
            | TextFormatFlags.NoPrefix | TextFormatFlags.EndEllipsis;
        public const TextFormatFlags Wrap = TextFormatFlags.NoPadding | TextFormatFlags.WordBreak
            | TextFormatFlags.NoPrefix | TextFormatFlags.TextBoxControl;

        public static GraphicsPath Rounded(RectangleF r, float radius)
        {
            GraphicsPath path = new GraphicsPath();
            float d = Math.Min(radius * 2, Math.Min(r.Width, r.Height));
            if (d <= 0.5f)
            {
                path.AddRectangle(r);
                return path;
            }
            path.AddArc(r.X, r.Y, d, d, 180, 90);
            path.AddArc(r.Right - d, r.Y, d, d, 270, 90);
            path.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
            path.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
            path.CloseFigure();
            return path;
        }

        public static void Fill(Graphics g, Color color, RectangleF r, float radius)
        {
            if (g == null) return;
            SmoothingMode before = g.SmoothingMode;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using (GraphicsPath path = Rounded(r, radius))
            using (SolidBrush brush = new SolidBrush(color))
            {
                g.FillPath(brush, path);
            }
            g.SmoothingMode = before;
        }

        /// Greyscale smoothing, like Windows 11's own flyouts. (ClearType
        /// drawn into an offscreen bitmap comes out heavy and fringed.)
        public const TextRenderingHint TextHint = TextRenderingHint.AntiAliasGridFit;

        public static void Stroke(Graphics g, Color color, RectangleF r, float radius, float width)
        {
            if (g == null) return;
            SmoothingMode before = g.SmoothingMode;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            RectangleF inner = RectangleF.Inflate(r, -width / 2, -width / 2);
            using (GraphicsPath path = Rounded(inner, Math.Max(0, radius - width / 2)))
            using (Pen pen = new Pen(color, width))
            {
                g.DrawPath(pen, path);
            }
            g.SmoothingMode = before;
        }

        public static void Oval(Graphics g, Color color, RectangleF r)
        {
            if (g == null) return;
            SmoothingMode before = g.SmoothingMode;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using (SolidBrush brush = new SolidBrush(color)) g.FillEllipse(brush, r);
            g.SmoothingMode = before;
        }

        // Measured through a Graphics: the overloads without one pad every
        // string by a quarter of an em or so, NoPadding or not.
        private static Bitmap probe;
        private static Graphics measurer;

        private static Graphics Measurer
        {
            get
            {
                if (measurer == null)
                {
                    probe = new Bitmap(1, 1, System.Drawing.Imaging.PixelFormat.Format32bppRgb);
                    measurer = Graphics.FromImage(probe);
                    measurer.TextRenderingHint = TextHint;
                }
                return measurer;
            }
        }

        public static Size Measure(string text, Font font)
        {
            if (string.IsNullOrEmpty(text)) return new Size(0, font.Height);
            return TextRenderer.MeasureText(Measurer, text, font, new Size(int.MaxValue, int.MaxValue), Line);
        }

        public static int WrappedHeight(string text, Font font, int width)
        {
            if (string.IsNullOrEmpty(text)) return 0;
            return TextRenderer.MeasureText(Measurer, text, font, new Size(Math.Max(1, width), int.MaxValue), Wrap).Height;
        }

        public static void Text(Graphics g, string text, Font font, Color color, Rectangle box, TextFormatFlags flags)
        {
            if (g == null || string.IsNullOrEmpty(text)) return;
            TextRenderer.DrawText(g, text, font, box, color, flags);
        }

        /// Letter-spaced small caps, like the Mac's section headings.
        public static Size Spaced(Graphics g, string text, Font font, Color color, int x, int y, double spacing)
        {
            // Each letter where the unspaced run would put it, plus the spacing so far.
            for (int i = 0; g != null && i < text.Length; i++)
            {
                int before = i == 0 ? 0 : Measure(text.Substring(0, i), font).Width;
                TextRenderer.DrawText(g, text[i].ToString(), font, new Point(x + before + (int)Math.Round(spacing * i), y), color, Line);
            }
            return new Size(Measure(text, font).Width + (int)Math.Round(spacing * Math.Max(0, text.Length - 1)), font.Height);
        }

        /// An icon-font glyph centred in a box.
        public static void Icon(Graphics g, string glyph, Font font, Color color, Rectangle box)
        {
            if (g == null) return;
            TextRenderer.DrawText(g, glyph, font, box, color,
                TextFormatFlags.NoPadding | TextFormatFlags.SingleLine | TextFormatFlags.HorizontalCenter
                | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
        }

        /// A bookmark ribbon: outlined, or filled when the thought is kept.
        public static void Bookmark(Graphics g, Color color, RectangleF box, bool filled, double scale)
        {
            if (g == null) return;
            float w = (float)(9 * scale), h = (float)(12.5 * scale);
            float x = box.X + (box.Width - w) / 2, y = box.Y + (box.Height - h) / 2;
            PointF[] shape =
            {
                new PointF(x, y), new PointF(x + w, y), new PointF(x + w, y + h),
                new PointF(x + w / 2, y + h - w * 0.42f), new PointF(x, y + h),
            };
            SmoothingMode before = g.SmoothingMode;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            if (filled)
            {
                using (SolidBrush brush = new SolidBrush(color)) g.FillPolygon(brush, shape);
            }
            using (Pen pen = new Pen(color, (float)Math.Max(1, 1.3 * scale)))
            {
                pen.LineJoin = LineJoin.Round;
                g.DrawPolygon(pen, shape);
            }
            g.SmoothingMode = before;
        }

        /// His sprite, every pixel a crisp square of `pixel` screen pixels.
        public static void Sprite(Graphics g, int[] pixels, int width, int height, int left, int top, int pixel)
        {
            if (g == null || pixels == null) return;
            SmoothingMode before = g.SmoothingMode;
            g.SmoothingMode = SmoothingMode.None;
            Dictionary<int, SolidBrush> brushes = new Dictionary<int, SolidBrush>();
            try
            {
                for (int y = 0; y < height; y++)
                {
                    for (int x = 0; x < width; x++)
                    {
                        int c = pixels[y * width + x];
                        if (((c >> 24) & 0xFF) == 0) continue;
                        SolidBrush brush;
                        if (!brushes.TryGetValue(c, out brush))
                        {
                            brush = new SolidBrush(Color.FromArgb(c));
                            brushes[c] = brush;
                        }
                        g.FillRectangle(brush, left + x * pixel, top + y * pixel, pixel, pixel);
                    }
                }
            }
            finally
            {
                foreach (SolidBrush b in brushes.Values) b.Dispose();
                g.SmoothingMode = before;
            }
        }

        /// A keyboard focus ring, Windows-style: two pixels of ink just outside.
        public static void FocusRing(Graphics g, Theme theme, Rectangle r, float radius, double scale)
        {
            if (g == null) return;
            float width = (float)Math.Max(2, Math.Round(2 * scale));
            RectangleF ring = RectangleF.Inflate(r, width + 1, width + 1);
            Stroke(g, theme.Dark ? Color.White : Color.Black, ring, radius + width + 1, width);
        }
    }

    /// Win32 for the 2.0 windows.
    internal static class WindowLook
    {
        [DllImport("dwmapi.dll")]
        private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);

        [DllImport("user32.dll")]
        private static extern int GetDpiForWindow(IntPtr hwnd);

        [DllImport("user32.dll")]
        public static extern bool SetForegroundWindow(IntPtr hwnd);

        [DllImport("user32.dll")]
        public static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int cx, int cy, uint flags);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern IntPtr LoadImage(IntPtr instance, IntPtr name, uint type, int cx, int cy, uint flags);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
        private static extern IntPtr GetModuleHandle(string name);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern IntPtr SendMessage(IntPtr hwnd, int message, IntPtr wParam, IntPtr lParam);

        [DllImport("user32.dll")]
        private static extern int GetSystemMetricsForDpi(int index, uint dpi);

        public const int WM_DPICHANGED = 0x02E0;
        public const int CS_DROPSHADOW = 0x20000;

        /// Rounded corners (Windows 11) and a title bar / border matching the theme.
        public static void Apply(IntPtr hwnd, bool dark, bool round)
        {
            try
            {
                int on = dark ? 1 : 0;
                if (DwmSetWindowAttribute(hwnd, 20 /* DWMWA_USE_IMMERSIVE_DARK_MODE */, ref on, 4) != 0)
                    DwmSetWindowAttribute(hwnd, 19 /* the same, before Windows 10 20H1 */, ref on, 4);
                if (round)
                {
                    int corners = 2;  // DWMWCP_ROUND
                    DwmSetWindowAttribute(hwnd, 33 /* DWMWA_WINDOW_CORNER_PREFERENCE */, ref corners, 4);
                }
            }
            catch (Exception) { }
        }

        public static int DpiOf(IntPtr hwnd, Point fallback)
        {
            try
            {
                int dpi = GetDpiForWindow(hwnd);
                if (dpi > 0) return dpi;
            }
            catch (Exception) { }
            return Native.DpiAt(fallback.X, fallback.Y);
        }

        /// Up on top of everything for a moment, then an ordinary window
        /// again: visible even when Windows won't let him take the focus.
        public static void Raise(Form form)
        {
            IntPtr hwnd = form.Handle;
            SetWindowPos(hwnd, new IntPtr(-1), 0, 0, 0, 0, 0x1 | 0x2 | 0x10);
            if (!form.TopMost) SetWindowPos(hwnd, new IntPtr(-2), 0, 0, 0, 0, 0x1 | 0x2 | 0x10);
            form.Activate();
            SetForegroundWindow(hwnd);
        }

        /// rick.exe's own icon (rick.ico, compiled in), at the sizes this
        /// window's DPI wants, for its title bar and taskbar button.
        public static void SetIcon(Form form, int dpi)
        {
            try
            {
                IntPtr module = GetModuleHandle(null);
                int big = 32, small = 16;
                try
                {
                    big = GetSystemMetricsForDpi(11 /* SM_CXICON */, (uint)dpi);
                    small = GetSystemMetricsForDpi(49 /* SM_CXSMICON */, (uint)dpi);
                }
                catch (Exception) { }
                // csc /win32icon stores the icon group as resource 32512.
                IntPtr bigIcon = LoadImage(module, new IntPtr(32512), 1 /* IMAGE_ICON */, big, big, 0);
                IntPtr smallIcon = LoadImage(module, new IntPtr(32512), 1, small, small, 0);
                if (bigIcon != IntPtr.Zero) SendMessage(form.Handle, 0x80 /* WM_SETICON */, new IntPtr(1), bigIcon);
                if (smallIcon != IntPtr.Zero) SendMessage(form.Handle, 0x80, IntPtr.Zero, smallIcon);
            }
            catch (Exception) { }
        }

        /// The rectangle a WM_DPICHANGED message suggests.
        public static Rectangle SuggestedRect(IntPtr lParam)
        {
            int[] r = new int[4];
            Marshal.Copy(lParam, r, 0, 4);
            return Rectangle.FromLTRB(r[0], r[1], r[2], r[3]);
        }
    }

    /// A window drawn entirely by a view: double-buffered into an opaque
    /// bitmap (so ClearType text has something to sit on), with keyboard
    /// focus moving between the view's controls.
    internal abstract class DrawnView
    {
        public Theme Theme = Theme.Light;
        public double Scale = 1;
        public readonly List<Hot> Hots = new List<Hot>();
        public string Hover;
        public string Pressed;
        public string Focused;
        public bool ShowFocus;

        protected int S(double dips) { return (int)Math.Round(dips * Scale); }

        /// Lays out (and with a Graphics, draws) everything; returns the size in pixels.
        public abstract Size Layout(Graphics g, int width);

        protected Hot AddHot(string action, Rectangle rect, string name, string tip, bool enabled)
        {
            Hot hot = new Hot();
            hot.Action = action;
            hot.Rect = rect;
            hot.Name = name;
            hot.Tip = tip;
            hot.Enabled = enabled;
            Hots.Add(hot);
            return hot;
        }

        public Hot HotAt(Point p)
        {
            for (int i = Hots.Count - 1; i >= 0; i--)
            {
                if (Hots[i].Rect.Contains(p)) return Hots[i];
            }
            return null;
        }

        public Hot Find(string action)
        {
            if (action == null) return null;
            foreach (Hot hot in Hots) if (hot.Action == action) return hot;
            return null;
        }

        public bool IsHover(string action) { return action != null && action == Hover; }
        public bool IsPressed(string action) { return action != null && action == Pressed; }
        public bool HasFocus(string action) { return ShowFocus && action != null && action == Focused; }

        /// The focus is on the last control (going forward) or the first (going back).
        public bool AtEdge(bool forward)
        {
            List<Hot> enabled = Hots.FindAll(delegate(Hot h) { return h.Enabled; });
            if (enabled.Count == 0) return true;
            if (Focused == null) return false;
            return enabled[forward ? enabled.Count - 1 : 0].Action == Focused;
        }

        /// The next enabled control after the focused one (Tab), or before (Shift+Tab).
        public void MoveFocus(bool forward)
        {
            List<Hot> enabled = Hots.FindAll(delegate(Hot h) { return h.Enabled; });
            if (enabled.Count == 0) { Focused = null; return; }
            int index = enabled.FindIndex(delegate(Hot h) { return h.Action == Focused; });
            if (index < 0) index = forward ? 0 : enabled.Count - 1;
            else index = (index + (forward ? 1 : -1) + enabled.Count) % enabled.Count;
            Focused = enabled[index].Action;
            ShowFocus = true;
        }

        public Bitmap Render(int width)
        {
            Size size = Layout(null, width);
            Bitmap bitmap = new Bitmap(Math.Max(1, size.Width), Math.Max(1, size.Height), System.Drawing.Imaging.PixelFormat.Format32bppRgb);
            using (Graphics g = Graphics.FromImage(bitmap))
            {
                g.Clear(Theme.Background);
                g.TextRenderingHint = Draw.TextHint;
                Layout(g, width);
            }
            return bitmap;
        }
    }

    /// Something to click, Tab to, and press with Enter or Space.
    internal sealed class Hot
    {
        public string Action;
        public Rectangle Rect;
        public string Name;
        public string Tip;
        public bool Enabled = true;
        public bool Checkbox;
        public bool Checked;
    }

    /// The Form side of a DrawnView: mouse, keyboard, tooltips, accessibility.
    internal class DrawnForm : Form
    {
        protected DrawnView View;
        private readonly ToolTip tips = new ToolTip();
        private string tipFor;
        private Bitmap buffer;
        public event Action<string> Pressed;

        public DrawnForm()
        {
            SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.Opaque, true);
            AutoScaleMode = AutoScaleMode.None;
            KeyPreview = true;
            tips.InitialDelay = 450;
            tips.ReshowDelay = 100;
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Size client = ClientSize;
            if (client.Width <= 0 || client.Height <= 0) return;
            if (buffer == null || buffer.Width != client.Width || buffer.Height != client.Height)
            {
                if (buffer != null) buffer.Dispose();
                buffer = new Bitmap(client.Width, client.Height, System.Drawing.Imaging.PixelFormat.Format32bppRgb);
            }
            using (Graphics g = Graphics.FromImage(buffer))
            {
                g.Clear(View.Theme.Background);
                g.TextRenderingHint = Draw.TextHint;
                PaintView(g);
            }
            e.Graphics.DrawImageUnscaled(buffer, 0, 0);
        }

        protected virtual void PaintView(Graphics g)
        {
            View.Layout(g, ClientSize.Width);
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                if (buffer != null) buffer.Dispose();
                tips.Dispose();
            }
            base.Dispose(disposing);
        }

        protected override void OnMouseMove(MouseEventArgs e)
        {
            base.OnMouseMove(e);
            Hot hot = View.HotAt(e.Location);
            string action = hot == null || !hot.Enabled ? null : hot.Action;
            Cursor = action == null ? Cursors.Default : Cursors.Hand;
            if (action != View.Hover)
            {
                View.Hover = action;
                Invalidate();
            }
            string tip = hot == null ? null : hot.Tip;
            if (tip != tipFor)
            {
                tipFor = tip;
                tips.SetToolTip(this, tip ?? "");
            }
        }

        protected override void OnMouseLeave(EventArgs e)
        {
            base.OnMouseLeave(e);
            if (View.Hover != null || View.Pressed != null)
            {
                View.Hover = null;
                View.Pressed = null;
                Invalidate();
            }
        }

        protected override void OnMouseDown(MouseEventArgs e)
        {
            base.OnMouseDown(e);
            if (e.Button != MouseButtons.Left) return;
            if (ActiveControl != null) ActiveControl = null;  // back from a hosted control
            Hot hot = View.HotAt(e.Location);
            View.Pressed = hot == null || !hot.Enabled ? null : hot.Action;
            View.ShowFocus = false;
            Invalidate();
        }

        protected override void OnMouseUp(MouseEventArgs e)
        {
            base.OnMouseUp(e);
            if (e.Button != MouseButtons.Left) return;
            Hot hot = View.HotAt(e.Location);
            string pressed = View.Pressed;
            View.Pressed = null;
            Invalidate();
            if (hot != null && hot.Enabled && hot.Action == pressed)
            {
                View.Focused = hot.Action;
                Press(hot.Action);
            }
        }

        protected void Press(string action)
        {
            Action<string> handler = Pressed;
            if (handler != null) handler(action);
        }

        protected override void OnShown(EventArgs e)
        {
            base.OnShown(e);
            ActiveControl = null;  // the drawn controls come first, not a hosted one
        }

        /// Tab order: the drawn controls, then any hosted ones, then round again.
        private void Step(bool forward)
        {
            if (View.AtEdge(forward) && Controls.Count > 0 && SelectNextControl(null, forward, true, true, false))
            {
                View.Focused = null;
                Invalidate();
                return;
            }
            View.MoveFocus(forward);
            Invalidate();
        }

        protected override bool ProcessCmdKey(ref Message msg, Keys keyData)
        {
            if (ActiveControl != null && ActiveControl.ContainsFocus)
            {
                // A hosted control keeps its own keys, apart from Esc and
                // Tab off its far end, which comes back to the drawn ones.
                if (keyData == Keys.Escape)
                {
                    Close();
                    return true;
                }
                bool tab = keyData == Keys.Tab, back = keyData == (Keys.Shift | Keys.Tab);
                if ((tab || back) && !SelectNextControl(ActiveControl, tab, true, true, false))
                {
                    ActiveControl = null;
                    Focus();
                    View.Focused = null;
                    View.MoveFocus(tab);
                    Invalidate();
                    return true;
                }
                return base.ProcessCmdKey(ref msg, keyData);
            }
            switch (keyData)
            {
                case Keys.Tab:
                case Keys.Down:
                case Keys.Right:
                    Step(true);
                    return true;
                case Keys.Shift | Keys.Tab:
                case Keys.Up:
                case Keys.Left:
                    Step(false);
                    return true;
                case Keys.Enter:
                case Keys.Space:
                    Hot hot = View.Find(View.Focused);
                    if (hot != null && hot.Enabled)
                    {
                        View.ShowFocus = true;
                        Press(hot.Action);
                        Invalidate();
                    }
                    else if (keyData == Keys.Enter)
                    {
                        EnterWithoutFocus();
                    }
                    return true;
                case Keys.Escape:
                    Close();
                    return true;
            }
            return base.ProcessCmdKey(ref msg, keyData);
        }

        protected virtual void EnterWithoutFocus() { }

        protected override AccessibleObject CreateAccessibilityInstance()
        {
            return new DrawnAccessible(this);
        }

        internal DrawnView ViewForAccessibility { get { return View; } }

        internal void PressForAccessibility(string action) { Press(action); }

        /// Screen readers see each control as a button or checkbox.
        private sealed class DrawnAccessible : Control.ControlAccessibleObject
        {
            private readonly DrawnForm form;

            public DrawnAccessible(DrawnForm form) : base(form) { this.form = form; }

            public override int GetChildCount() { return form.View.Hots.Count; }

            public override AccessibleObject GetChild(int index)
            {
                if (index < 0 || index >= form.View.Hots.Count) return null;
                return new HotAccessible(form, form.View.Hots[index], this);
            }
        }

        private sealed class HotAccessible : AccessibleObject
        {
            private readonly DrawnForm form;
            private readonly Hot hot;
            private readonly AccessibleObject parent;

            public HotAccessible(DrawnForm form, Hot hot, AccessibleObject parent)
            {
                this.form = form;
                this.hot = hot;
                this.parent = parent;
            }

            public override string Name { get { return hot.Name; } }
            public override string Description { get { return hot.Tip; } }
            public override AccessibleRole Role { get { return hot.Checkbox ? AccessibleRole.CheckButton : AccessibleRole.PushButton; } }
            public override AccessibleObject Parent { get { return parent; } }
            public override Rectangle Bounds { get { return form.RectangleToScreen(hot.Rect); } }
            public override string DefaultAction { get { return hot.Checkbox ? "Toggle" : "Press"; } }

            public override AccessibleStates State
            {
                get
                {
                    AccessibleStates states = AccessibleStates.Focusable;
                    if (!hot.Enabled) states |= AccessibleStates.Unavailable;
                    if (hot.Checkbox && hot.Checked) states |= AccessibleStates.Checked;
                    if (form.View.Focused == hot.Action) states |= AccessibleStates.Focused;
                    return states;
                }
            }

            public override void DoDefaultAction()
            {
                if (hot.Enabled) form.PressForAccessibility(hot.Action);
            }
        }
    }
}
