// The companion panel (2.0), opened from the tray icon: his pose for the
// moment, what's going on, every session with its last hour, his last
// thought on paper, and three things to do together. Everything it shows
// comes from one PanelModel, so the controller only describes the moment and
// the panel draws it (Sources/CompanionPanel.swift on the Mac).

using System;
using System.Collections.Generic;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace Rick
{
    internal sealed class PanelModel
    {
        public string Status = "Keeping you company";
        public string StatusPhase;
        /// The pose that matches the status, for the header.
        public int[] Pose;
        public string Version = "";
        public List<Session> Sessions = new List<Session>();
        public double Now;
        /// Host exe to a name for "Take me there", for hosts with a window open now.
        public Dictionary<string, string> HostNames = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        public string EmptyHint = "";
        public string Thought = "";
        public bool ThoughtKept;
        public bool Focusing;
        public int FocusMinutesLeft;
        public bool Breathing;
        public bool Quiet;
        public bool CanClearReady;
        public string Notice = "";
        /// More blocks, between the sessions and his thought, in order.
        public List<PanelSection> Sections = new List<PanelSection>();
        /// More footer links, { action, title }, before Settings ("room", "Room").
        public List<string[]> Links = new List<string[]>();
    }

    /// A block the panel makes room for between the sessions and his thought:
    /// drawn by the panel through Paint, or a WinForms control it hosts in
    /// that space (Control), sized to the panel's content width. Add them in
    /// Buddy.AddPanelSections; their actions arrive in Buddy.PanelAction.
    internal abstract class PanelSection
    {
        /// Stable across refreshes: a hosted control stays put while the id does.
        public string Id = "";

        /// Height in pixels for a content `width` in pixels at `scale` (DPI / 96).
        public abstract int Height(int width, double scale, Theme theme);

        /// Draw it (a hosted control draws itself and can leave this alone).
        public virtual void Paint(Graphics g, Rectangle bounds, Theme theme, double scale) { }

        /// A control the panel places over the section's bounds, or null.
        public virtual Control Control { get { return null; } }
    }

    /// The simplest section: a control of a given height in DIPs.
    internal sealed class ControlSection : PanelSection
    {
        private readonly Control control;
        private readonly double heightDips;

        public ControlSection(string id, Control control, double heightDips)
        {
            Id = id;
            this.control = control;
            this.heightDips = heightDips;
        }

        public override int Height(int width, double scale, Theme theme) { return (int)Math.Round(heightDips * scale); }
        public override Control Control { get { return control; } }
    }

    internal sealed class PanelView : DrawnView
    {
        public const int WidthDips = 360;
        public const int MaxRows = 5;
        public PanelModel Model = new PanelModel();
        public SpriteSet Sprites;
        /// Where each section landed in the last layout, by id.
        public readonly Dictionary<string, Rectangle> SectionBounds = new Dictionary<string, Rectangle>();

        public static string Label(string phase)
        {
            switch (phase)
            {
                case "waiting": return "Needs you";
                case "working": return "Working";
                case "ready": return "Ready";
                case "unknown": return "Quiet a while";
            }
            return "Connected";
        }

        public int PixelWidth { get { return S(WidthDips); } }

        public override Size Layout(Graphics g, int width)
        {
            Hots.Clear();
            PanelModel m = Model;
            Theme t = Theme;
            int left = S(20), contentWidth = S(WidthDips) - 2 * S(20);
            int y = S(18);

            // Header: his pose for the moment, his name, what's going on.
            int pixel = Math.Max(1, (int)Math.Round(1.5 * Scale, MidpointRounding.AwayFromZero));
            int spriteW = Sprites == null ? S(39) : Sprites.Width * pixel;
            int spriteH = Sprites == null ? S(57) : Sprites.Height * pixel;
            Font name = Fonts.Georgia(25, Scale);
            Font pillFont = Fonts.Ui(11, true, Scale);
            Font status = Fonts.Ui(13, true, Scale);
            string version = string.IsNullOrEmpty(m.Version) ? "2.0" : m.Version;
            Size nameSize = Draw.Measure("Rick", name);
            Size pillText = Draw.Measure(version, pillFont);
            int pillW = pillText.Width + S(16), pillH = S(20);
            int nameRowH = Math.Max(nameSize.Height, pillH);
            int statusH = status.Height;
            int titlesH = nameRowH + S(3) + statusH;
            int headerH = Math.Max(spriteH, titlesH);
            if (g != null && m.Pose != null && Sprites != null)
                Draw.Sprite(g, m.Pose, Sprites.Width, Sprites.Height, left, y + (headerH - spriteH) / 2, pixel);
            int tx = left + spriteW + S(14);
            int ty = y + (headerH - titlesH) / 2;
            Draw.Text(g, "Rick", name, t.Label, new Rectangle(tx, ty + (nameRowH - nameSize.Height) / 2, nameSize.Width + S(4), nameSize.Height), Draw.Line);
            Rectangle pill = new Rectangle(tx + nameSize.Width + S(8), ty + (nameRowH - pillH) / 2 + S(1), pillW, pillH);
            Draw.Fill(g, Theme.Over(Theme.Working, 0.14, t.Background), pill, pillH / 2f);
            Draw.Text(g, version, pillFont, Theme.Working, new Rectangle(pill.X + (pillW - pillText.Width) / 2, pill.Y + (pillH - pillText.Height) / 2, pillText.Width + 2, pillText.Height), Draw.Line);
            Color statusColor = m.StatusPhase == "waiting" ? Theme.Waiting : t.Label;
            Draw.Text(g, m.Status, status, statusColor, new Rectangle(tx, ty + nameRowH + S(3), left + contentWidth - tx, statusH), Draw.Line);
            y += headerH + S(14);

            // A rule.
            int rule = Math.Max(1, S(1));
            if (g != null) using (SolidBrush brush = new SolidBrush(t.Rule)) g.FillRectangle(brush, left, y, contentWidth, rule);
            y += rule + S(14);

            // Sessions.
            Font section = Fonts.Ui(10.5, true, Scale);
            Font link = Fonts.Ui(12, false, Scale);
            int headH = S(22);
            Draw.Spaced(g, "SESSIONS", section, t.Tertiary, left, y + (headH - section.Height) / 2, 0.8 * Scale);
            if (m.CanClearReady) LinkHot(g, "review", "Clear ready", "Clear ready sessions from the list", link, left + contentWidth, y, headH, true);
            y += headH + S(8);

            int shown = Math.Min(MaxRows, m.Sessions.Count);
            for (int i = 0; i < shown; i++)
            {
                Row(g, m.Sessions[i], new Rectangle(left, y, contentWidth, S(54)));
                y += S(54) + (i + 1 < shown ? S(10) : 0);
            }
            if (shown > 0) y += S(14);
            int extra = m.Sessions.Count - shown;
            string hint = shown == 0 ? m.EmptyHint : (extra > 0 ? "+" + extra + " more sessions" : "");
            if (!string.IsNullOrEmpty(hint))
            {
                Font small = Fonts.Ui(12, false, Scale);
                int h = Draw.WrappedHeight(hint, small, contentWidth - S(30));
                Draw.Text(g, hint, small, t.Secondary, new Rectangle(left, y, contentWidth - S(30), h), Draw.Wrap);
                y += h + S(14);
            }

            // Anything else that wants a place here.
            SectionBounds.Clear();
            foreach (PanelSection block in m.Sections)
            {
                int h = Math.Max(0, block.Height(contentWidth, Scale, t));
                Rectangle bounds = new Rectangle(left, y, contentWidth, h);
                SectionBounds[block.Id] = bounds;
                if (g != null) block.Paint(g, bounds, t, Scale);
                if (h > 0) y += h + S(14);
            }

            // His last thought, on paper.
            Font georgia = Fonts.Georgia(18, Scale);
            string thought = string.IsNullOrEmpty(m.Thought) ? "Here when you need me." : "“" + m.Thought + "”";
            int textW = contentWidth - S(32);
            int thoughtH = Draw.WrappedHeight(thought, georgia, textW);
            int cardH = S(14) + thoughtH + S(4) + S(30) + S(8);
            Rectangle card = new Rectangle(left, y, contentWidth, cardH);
            Draw.Fill(g, t.Card, card, S(12));
            Draw.Text(g, thought, georgia, t.Label, new Rectangle(left + S(16), y + S(14), textW, thoughtH), Draw.Wrap);
            bool hasThought = !string.IsNullOrEmpty(m.Thought);
            Rectangle picture = new Rectangle(card.Right - S(8) - S(30), card.Bottom - S(8) - S(30), S(30), S(30));
            Rectangle keep = new Rectangle(picture.X - S(2) - S(30), picture.Y, S(30), S(30));
            IconButton(g, "keep", keep, null, m.ThoughtKept, Theme.Working, hasThought, t.Card,
                m.ThoughtKept ? "Kept" : "Keep this thought", m.ThoughtKept ? "Kept in Saved thoughts" : "Keep this thought");
            IconButton(g, "picture", picture, Glyph.Photo, false, Theme.Working, hasThought, t.Card,
                "Copy as a picture", "Copy as a picture to share");
            y += cardH + S(14);

            // Three things to do together.
            int tileW = (contentWidth - 2 * S(8)) / 3;
            int tileH = S(68);
            Tile(g, "focus", new Rectangle(left, y, tileW, tileH), Glyph.Sun, m.Focusing ? "End our sit" : "Sit with me",
                m.Focusing ? Math.Max(1, m.FocusMinutesLeft) + " min left" : "25 minutes", m.Focusing, Theme.Working);
            Tile(g, "breath", new Rectangle(left + tileW + S(8), y, tileW, tileH), Glyph.Wind, m.Breathing ? "End breath" : "Breathe",
                "1 minute", m.Breathing, Theme.Ready);
            Tile(g, "quiet", new Rectangle(left + contentWidth - tileW, y, tileW, tileH), Glyph.Moon, m.Quiet ? "End quiet" : "Quiet",
                "1 hour", m.Quiet, t.Indigo);
            y += tileH + S(14);

            // Footer.
            int fx = left;
            fx = FooterLink(g, "saved", "Saved thoughts", link, fx, y, headH) + S(14);
            fx = FooterLink(g, "whatsnew", "What’s new", link, fx, y, headH) + S(14);
            foreach (string[] more in m.Links) fx = FooterLink(g, more[0], more[1], link, fx, y, headH) + S(14);
            FooterLink(g, "settings", "Settings", link, fx, y, headH);
            y += headH;

            if (!string.IsNullOrEmpty(m.Notice))
            {
                Font notice = Fonts.Ui(11.5, false, Scale);
                int h = Draw.WrappedHeight(m.Notice, notice, contentWidth);
                y += S(12);
                Draw.Text(g, m.Notice, notice, t.Secondary, new Rectangle(left, y, contentWidth, h), Draw.Wrap);
                y += h;
            }
            y += S(16);
            return new Size(S(WidthDips), y);
        }

        /// One agent session: a status dot, the project, how long it's been in
        /// this phase, its helpers, and the last hour as a thin coloured bar.
        private void Row(Graphics g, Session session, Rectangle r)
        {
            Theme t = Theme;
            double now = Model.Now;
            string phase = session.EffectivePhase(now);
            Color color = t.PhaseColor(phase);
            string hostName = null;
            if (session.Host != null) Model.HostNames.TryGetValue(session.Host, out hostName);
            int right = r.Right - (hostName == null ? 0 : S(34));
            if (hostName != null)
            {
                Rectangle go = new Rectangle(r.Right - S(28), r.Y + S(2), S(28), S(28));
                IconButton(g, "go:" + session.Id, go, Glyph.OpenIn, false, Theme.Working, true, t.Background,
                    "Take me to " + hostName + " (" + session.Project + ")", "Take me to " + hostName);
            }

            // The dot. Needs-you gets a soft halo, so it reads first.
            RectangleF dot = new RectangleF(r.X + S(1), r.Y + S(7), S(9), S(9));
            if (phase == "waiting") Draw.Oval(g, Theme.Over(color, 0.22, t.Background), RectangleF.Inflate(dot, S(3), S(3)));
            Draw.Oval(g, color, dot);

            // Right: "Needs you · 2m".
            string state = Label(phase) + " · " + Session.ShortDuration(now - session.PhaseSince);
            Font stateFont = Fonts.Ui(11.5, true, Scale);
            Size stateSize = Draw.Measure(state, stateFont);
            Draw.Text(g, state, stateFont, phase == "waiting" ? color : t.Secondary,
                new Rectangle(right - stateSize.Width, r.Y + S(3), stateSize.Width + 1, stateSize.Height), Draw.Line);

            // The project, truncated to leave room for the state.
            Font project = Fonts.Ui(13, true, Scale);
            Draw.Text(g, session.Project, project, t.Label,
                new Rectangle(r.X + S(18), r.Y + S(1), Math.Max(S(20), right - r.X - stateSize.Width - S(26)), project.Height), Draw.Line);

            // Under it: which agent, what it said, its helpers.
            List<string> parts = new List<string>();
            parts.Add(session.AgentName);
            if (phase == "waiting" && !string.IsNullOrEmpty(session.Detail)) parts.Add(session.Detail);
            int helpers = session.HelperCount;
            if (helpers > 0) parts.Add(helpers == 1 ? "1 helper" : helpers + " helpers");
            Font detail = Fonts.Ui(11.5, false, Scale);
            Draw.Text(g, string.Join(" · ", parts.ToArray()), detail, t.Secondary,
                new Rectangle(r.X + S(18), r.Y + S(20), right - r.X - S(18), detail.Height), Draw.Line);

            // The last hour, oldest on the left. Gaps are time before we knew.
            RectangleF track = new RectangleF(r.X + S(18), r.Y + S(41), right - r.X - S(18), Math.Max(3, S(5)));
            Draw.Fill(g, t.Track, track, track.Height / 2);
            if (g == null) return;
            const double window = 3600;
            System.Drawing.Drawing2D.GraphicsPath clip = Draw.Rounded(track, track.Height / 2);
            Region before = g.Clip;
            g.SetClip(clip, System.Drawing.Drawing2D.CombineMode.Intersect);
            foreach (Session.Run run in session.Segments(now, window))
            {
                if (run.Phase == "idle") continue;
                float x0 = track.X + (float)(track.Width * (run.Start - (now - window)) / window);
                float x1 = track.X + (float)(track.Width * (run.End - (now - window)) / window);
                Color fill = Theme.Over(t.PhaseColor(run.Phase), run.Phase == "unknown" ? 0.35 : 0.9, t.Track);
                using (SolidBrush brush = new SolidBrush(fill))
                    g.FillRectangle(brush, x0, track.Y, Math.Max((float)(1.5 * Scale), x1 - x0), track.Height);
            }
            g.Clip = before;
            clip.Dispose();
        }

        private void IconButton(Graphics g, string action, Rectangle r, string glyph, bool on, Color tint, bool enabled,
            Color under, string name, string tip)
        {
            AddHot(action, r, name, tip, enabled);
            Theme t = Theme;
            bool hover = enabled && IsHover(action), pressed = enabled && IsPressed(action);
            if (hover || pressed || on)
            {
                Color fill = on ? Theme.Over(tint, 0.16, under) : Theme.Over(t.Label, pressed ? 0.12 : 0.07, under);
                Draw.Fill(g, fill, r, S(7));
            }
            Color ink = !enabled ? t.Tertiary : on ? tint : (hover ? t.Label : t.Secondary);
            if (action == "keep") Draw.Bookmark(g, ink, r, on, Scale);
            else Draw.Icon(g, glyph, Fonts.Icons(14, Scale), ink, r);
            if (HasFocus(action)) Draw.FocusRing(g, t, r, S(7), Scale);
        }

        private void Tile(Graphics g, string action, Rectangle r, string glyph, string title, string subtitle, bool on, Color tint)
        {
            Theme t = Theme;
            AddHot(action, r, title + ", " + subtitle, null, true);
            Color fill = on ? Theme.Over(tint, 0.16, t.Background) : t.Tile;
            if (IsHover(action) || IsPressed(action)) fill = Theme.Over(t.Label, IsPressed(action) ? 0.10 : 0.05, fill);
            Draw.Fill(g, fill, r, S(10));
            if (on) Draw.Stroke(g, Theme.Over(tint, 0.55, t.Background), r, S(10), Math.Max(1, S(1)));
            Draw.Icon(g, glyph, Fonts.Icons(15, Scale), on ? tint : t.Label, new Rectangle(r.X + S(10), r.Y + S(9), S(20), S(20)));
            Font titleFont = Fonts.Ui(12.5, true, Scale);
            Font subFont = Fonts.Ui(11, false, Scale);
            Draw.Text(g, title, titleFont, t.Label, new Rectangle(r.X + S(12), r.Y + S(32), r.Width - S(16), titleFont.Height), Draw.Line);
            Draw.Text(g, subtitle, subFont, t.Secondary, new Rectangle(r.X + S(12), r.Y + S(48), r.Width - S(16), subFont.Height), Draw.Line);
            if (HasFocus(action)) Draw.FocusRing(g, t, r, S(10), Scale);
        }

        /// A text link ending at `rightEdge`.
        private void LinkHot(Graphics g, string action, string text, string tip, Font font, int rightEdge, int y, int h, bool enabled)
        {
            Size size = Draw.Measure(text, font);
            Rectangle r = new Rectangle(rightEdge - size.Width - S(4), y, size.Width + S(4), h);
            LinkAt(g, action, text, tip, font, r);
        }

        private int FooterLink(Graphics g, string action, string text, Font font, int x, int y, int h)
        {
            Size size = Draw.Measure(text, font);
            Rectangle r = new Rectangle(x, y, size.Width + S(4), h);
            LinkAt(g, action, text, null, font, r);
            return r.Right;
        }

        private void LinkAt(Graphics g, string action, string text, string tip, Font font, Rectangle r)
        {
            Theme t = Theme;
            AddHot(action, r, text, tip, true);
            bool hover = IsHover(action);
            Size size = Draw.Measure(text, font);
            int ty = r.Y + (r.Height - size.Height) / 2;
            Draw.Text(g, text, font, hover ? t.Label : t.Secondary, new Rectangle(r.X + S(2), ty, size.Width + 1, size.Height), Draw.Line);
            if (hover && g != null)
            {
                using (SolidBrush brush = new SolidBrush(t.Label))
                    g.FillRectangle(brush, r.X + S(2), ty + size.Height - Math.Max(1, S(2)), size.Width, Math.Max(1, S(1)));
            }
            if (HasFocus(action)) Draw.FocusRing(g, t, r, S(4), Scale);
        }
    }

    /// The panel's window: borderless, rounded, shadowed, above the tray on
    /// whichever edge the taskbar is, gone when it loses focus or on Esc.
    internal sealed class CompanionForm : DrawnForm
    {
        private readonly PanelView panel = new PanelView();
        private Rectangle anchor;
        private bool keepBottom = true;
        public DateTime ClosedAt = DateTime.MinValue;

        [StructLayout(LayoutKind.Sequential)]
        private struct RECT { public int Left, Top, Right, Bottom; }

        [StructLayout(LayoutKind.Sequential)]
        private struct APPBARDATA
        {
            public int cbSize;
            public IntPtr hWnd;
            public uint uCallbackMessage;
            public uint uEdge;
            public RECT rc;
            public IntPtr lParam;
        }

        [DllImport("shell32.dll")]
        private static extern IntPtr SHAppBarMessage(uint message, ref APPBARDATA data);

        public CompanionForm(SpriteSet sprites)
        {
            View = panel;
            panel.Sprites = sprites;
            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar = false;
            StartPosition = FormStartPosition.Manual;
            TopMost = true;
            Text = "Rick";
        }

        public PanelView PanelView { get { return panel; } }

        protected override CreateParams CreateParams
        {
            get
            {
                CreateParams cp = base.CreateParams;
                cp.ExStyle |= Native.WS_EX_TOOLWINDOW;
                cp.ClassStyle |= WindowLook.CS_DROPSHADOW;
                return cp;
            }
        }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            WindowLook.Apply(Handle, panel.Theme.Dark, true);
        }

        protected override void OnActivated(EventArgs e)
        {
            base.OnActivated(e);
            everActive = true;
        }

        protected override void OnDeactivate(EventArgs e)
        {
            base.OnDeactivate(e);
            if (Visible) Close();
        }

        private bool everActive;
        private IntPtr frontAtOpen;

        /// Once a second. If Windows never let it take the focus, it can't
        /// lose it either: close it once you've clicked something else.
        public void CheckFocus()
        {
            if (everActive || !Visible) return;
            IntPtr front = HostApp.GetForegroundWindow();
            if (front != Handle && front != frontAtOpen) Close();
        }

        protected override void OnFormClosed(FormClosedEventArgs e)
        {
            ClosedAt = DateTime.UtcNow;
            base.OnFormClosed(e);
        }

        public void SetModel(PanelModel model, Theme theme)
        {
            bool themeChanged = theme.Dark != panel.Theme.Dark;
            panel.Model = model;
            panel.Theme = theme;
            if (themeChanged && IsHandleCreated) WindowLook.Apply(Handle, theme.Dark, true);
            if (Visible) Fit();
            PlaceSections();
            Invalidate();
        }

        /// Hosted section controls, over the space the layout made for them.
        private void PlaceSections()
        {
            panel.Layout(null, panel.PixelWidth);
            List<Control> wanted = new List<Control>();
            foreach (PanelSection section in panel.Model.Sections)
            {
                Control control = section.Control;
                Rectangle bounds;
                if (control == null || !panel.SectionBounds.TryGetValue(section.Id, out bounds)) continue;
                wanted.Add(control);
                if (!Controls.Contains(control)) Controls.Add(control);
                if (control.Bounds != bounds) control.Bounds = bounds;
            }
            foreach (Control control in HostedControls())
            {
                if (!wanted.Contains(control)) Controls.Remove(control);
            }
        }

        private List<Control> HostedControls()
        {
            List<Control> all = new List<Control>();
            foreach (Control control in Controls) all.Add(control);
            return all;
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            // The sections own their controls: hand them back, not disposed with the panel.
            foreach (Control control in HostedControls()) Controls.Remove(control);
            base.OnFormClosing(e);
        }

        /// Opens above `trayIcon` (screen pixels) and takes the focus.
        public void Open(Rectangle trayIcon)
        {
            anchor = trayIcon;
            Point center = new Point(anchor.X + anchor.Width / 2, anchor.Y + anchor.Height / 2);
            panel.Scale = Native.DpiAt(center.X, center.Y) / 96.0;
            Size size = panel.Layout(null, panel.PixelWidth);
            Rectangle place = Placement(size);
            Bounds = place;
            Show();
            // The monitor may not be the one we guessed; fix the scale and place again.
            int dpi = WindowLook.DpiOf(Handle, center);
            if (Math.Abs(dpi / 96.0 - panel.Scale) > 0.001)
            {
                panel.Scale = dpi / 96.0;
                size = panel.Layout(null, panel.PixelWidth);
                Bounds = Placement(size);
            }
            panel.Focused = null;
            panel.ShowFocus = false;
            PlaceSections();
            WindowLook.Raise(this);
            frontAtOpen = HostApp.GetForegroundWindow();
        }

        private const uint ABM_GETTASKBARPOS = 5;

        /// Near the icon, inside the work area, on the taskbar's side.
        private Rectangle Placement(Size size)
        {
            Point center = new Point(anchor.X + anchor.Width / 2, anchor.Y + anchor.Height / 2);
            Screen screen = Screen.FromPoint(center);
            Rectangle work = screen.WorkingArea, bounds = screen.Bounds;
            int margin = (int)Math.Round(12 * panel.Scale);
            uint edge = 3;  // ABE_BOTTOM
            Rectangle bar = Rectangle.Empty;
            try
            {
                APPBARDATA data = new APPBARDATA();
                data.cbSize = Marshal.SizeOf(typeof(APPBARDATA));
                if (SHAppBarMessage(ABM_GETTASKBARPOS, ref data) != IntPtr.Zero)
                {
                    bar = Rectangle.FromLTRB(data.rc.Left, data.rc.Top, data.rc.Right, data.rc.Bottom);
                    if (bar.IntersectsWith(bounds)) edge = data.uEdge;
                    else bar = Rectangle.Empty;
                }
            }
            catch (Exception) { }
            if (bar.IsEmpty)
            {
                // Another monitor's taskbar, or none: read the edge off the work area.
                if (work.Top > bounds.Top) edge = 1;
                else if (work.Left > bounds.Left) edge = 0;
                else if (work.Right < bounds.Right) edge = 2;
                else edge = 3;
            }
            // An auto-hiding taskbar leaves the work area whole; keep clear of it anyway.
            Rectangle area = work;
            if (!bar.IsEmpty && work == bounds)
            {
                switch (edge)
                {
                    case 0: area = Rectangle.FromLTRB(bar.Right, work.Top, work.Right, work.Bottom); break;
                    case 1: area = Rectangle.FromLTRB(work.Left, bar.Bottom, work.Right, work.Bottom); break;
                    case 2: area = Rectangle.FromLTRB(work.Left, work.Top, bar.Left, work.Bottom); break;
                    default: area = Rectangle.FromLTRB(work.Left, work.Top, work.Right, bar.Top); break;
                }
            }
            int w = size.Width, h = Math.Min(size.Height, area.Height - 2 * margin);
            int x, y;
            switch (edge)
            {
                case 0:  // left
                    x = area.Left + margin;
                    y = Clamp(center.Y - h + anchor.Height, area.Top + margin, area.Bottom - h - margin);
                    keepBottom = true;
                    break;
                case 2:  // right
                    x = area.Right - w - margin;
                    y = Clamp(center.Y - h + anchor.Height, area.Top + margin, area.Bottom - h - margin);
                    keepBottom = true;
                    break;
                case 1:  // top
                    x = Clamp(center.X - w / 2, area.Left + margin, area.Right - w - margin);
                    y = area.Top + margin;
                    keepBottom = false;
                    break;
                default:  // bottom
                    x = Clamp(center.X - w / 2, area.Left + margin, area.Right - w - margin);
                    y = area.Bottom - h - margin;
                    keepBottom = true;
                    break;
            }
            return new Rectangle(x, y, w, h);
        }

        private static int Clamp(int value, int low, int high)
        {
            return high < low ? low : Math.Max(low, Math.Min(value, high));
        }

        /// Sessions came or went: keep the edge by the taskbar where it was.
        private void Fit()
        {
            Size size = panel.Layout(null, panel.PixelWidth);
            if (size == ClientSize) return;
            Rectangle now = Bounds;
            int top = keepBottom ? now.Bottom - size.Height : now.Top;
            Rectangle area = Screen.FromRectangle(now).WorkingArea;
            top = Math.Max(area.Top, top);
            Bounds = new Rectangle(now.X, top, size.Width, size.Height);
        }

        protected override void WndProc(ref Message m)
        {
            if (m.Msg == WindowLook.WM_DPICHANGED)
            {
                int dpi = m.WParam.ToInt32() & 0xFFFF;
                panel.Scale = dpi / 96.0;
                Rectangle suggested = WindowLook.SuggestedRect(m.LParam);
                Size size = panel.Layout(null, panel.PixelWidth);
                Bounds = new Rectangle(suggested.X, keepBottom ? suggested.Bottom - size.Height : suggested.Y, size.Width, size.Height);
                Invalidate();
                m.Result = IntPtr.Zero;
                return;
            }
            base.WndProc(ref m);
        }
    }
}
