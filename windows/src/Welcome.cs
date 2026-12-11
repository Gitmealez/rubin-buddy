// Welcome (2.0): a first-run card for new people, and "What's new" for
// everyone who had him before. What changed, then what he should follow, in
// one place. Every switch is the same one as in his menu; nothing here is a
// separate preference (Sources/Welcome.swift on the Mac).

using System;
using System.Collections.Generic;
using System.Drawing;
using System.Windows.Forms;

namespace Rick
{
    internal sealed class WelcomeChoice
    {
        public string Id;
        public string Title;
        public string Note;
        public WelcomeChoice(string id, string title, string note) { Id = id; Title = title; Note = note; }
    }

    internal sealed class WelcomeView : DrawnView
    {
        public const int WidthDips = 400;
        public bool Returning;
        public int[] Icon;
        public SpriteSet Sprites;
        public List<WelcomeChoice> Choices = new List<WelcomeChoice>();
        public Func<string, bool> IsOn;

        public static readonly string[][] News =
        {
            new[] { Glyph.People, "Little helpers",
                "One appears beside him for every subagent Claude Code runs, and leaves when it’s done." },
            new[] { Glyph.Hand, "A knock on the glass",
                "When an agent asks permission he knocks and says which project. Click him to go straight there." },
            new[] { Glyph.Chart, "Every session at a glance",
                "Click his tray icon for the companion panel, with the last hour of every session." },
            new[] { Glyph.Photo, "Thoughts worth keeping",
                "Keep a line you like, copy it as a picture, or save a GIF of him to share." },
            new[] { Glyph.Sparkle, "Beta updates, if you like",
                "Get new things a little early. In Settings, whenever you want." },
        };

        public int PixelWidth { get { return S(WidthDips); } }

        public override Size Layout(Graphics g, int width)
        {
            Hots.Clear();
            Theme t = Theme;
            int left = S(26), contentWidth = S(WidthDips) - 2 * S(26);
            int y = S(24);

            // Header: waving, his name, a line about him.
            int pixel = Math.Max(1, (int)Math.Round(2 * Scale, MidpointRounding.AwayFromZero));
            int spriteW = Sprites == null ? S(52) : Sprites.Width * pixel;
            int spriteH = Sprites == null ? S(76) : Sprites.Height * pixel;
            Font titleFont = Fonts.Georgia(28, Scale);
            Font subFont = Fonts.Ui(13, false, Scale);
            string title = Returning ? "Rick 2.0" : "Hello. I’m Rick.";
            string subtitle = Returning ? "A little more company. Here’s what’s new."
                : "A little company for the work. Here’s what I can do.";
            int textX = left + spriteW + S(16);
            int textW = left + contentWidth - textX;
            int titleH = Draw.WrappedHeight(title, titleFont, textW);
            int subH = Draw.WrappedHeight(subtitle, subFont, textW);
            int titlesH = titleH + S(4) + subH;
            int headerH = Math.Max(spriteH, titlesH);
            if (g != null && Icon != null && Sprites != null)
                Draw.Sprite(g, Icon, Sprites.Width, Sprites.Height, left, y + (headerH - spriteH) / 2, pixel);
            int ty = y + (headerH - titlesH) / 2;
            Draw.Text(g, title, titleFont, t.Label, new Rectangle(textX, ty, textW, titleH), Draw.Wrap);
            Draw.Text(g, subtitle, subFont, t.Secondary, new Rectangle(textX, ty + titleH + S(4), textW, subH), Draw.Wrap);
            y += headerH + S(18);

            Font section = Fonts.Ui(10.5, true, Scale);
            Draw.Spaced(g, Returning ? "NEW IN 2.0" : "WHAT HE DOES", section, t.Tertiary, left, y, 0.8 * Scale);
            y += section.Height + S(10);

            Font nameFont = Fonts.Ui(13, true, Scale);
            Font bodyFont = Fonts.Ui(12, false, Scale);
            Font iconFont = Fonts.Icons(16, Scale);
            foreach (string[] item in News)
            {
                int wordsX = left + S(24) + S(10);
                int wordsW = left + contentWidth - wordsX;
                int bodyH = Draw.WrappedHeight(item[2], bodyFont, wordsW);
                Draw.Icon(g, item[0], iconFont, Theme.Working, new Rectangle(left, y, S(24), S(20)));
                Draw.Text(g, item[1], nameFont, t.Label, new Rectangle(wordsX, y, wordsW, nameFont.Height), Draw.Line);
                Draw.Text(g, item[2], bodyFont, t.Secondary, new Rectangle(wordsX, y + nameFont.Height + S(2), wordsW, bodyH), Draw.Wrap);
                y += nameFont.Height + S(2) + bodyH + S(10);
            }
            y += S(4);
            int rule = Math.Max(1, S(1));
            if (g != null) using (SolidBrush brush = new SolidBrush(t.Rule)) g.FillRectangle(brush, left, y, contentWidth, rule);
            y += rule + S(14);

            Draw.Spaced(g, "HE FOLLOWS, AND HE’S AROUND", section, t.Tertiary, left, y, 0.8 * Scale);
            y += section.Height + S(8);

            Font checkFont = Fonts.Ui(13, false, Scale);
            Font noteFont = Fonts.Ui(11, false, Scale);
            foreach (WelcomeChoice choice in Choices)
            {
                bool on = IsOn != null && IsOn(choice.Id);
                int rowH = string.IsNullOrEmpty(choice.Note) ? S(24) : S(38);
                Size titleSize = Draw.Measure(choice.Title, checkFont);
                int noteW = string.IsNullOrEmpty(choice.Note) ? 0 : Draw.Measure(choice.Note, noteFont).Width;
                Rectangle hit = new Rectangle(left, y, Math.Min(contentWidth, S(27) + Math.Max(titleSize.Width, noteW) + S(4)), rowH);
                Hot hot = AddHot(choice.Id, hit, choice.Title, choice.Note, true);
                hot.Checkbox = true;
                hot.Checked = on;
                Rectangle box = new Rectangle(left, y + S(3), S(17), S(17));
                if (on)
                {
                    Draw.Fill(g, IsHover(choice.Id) ? Theme.Over(Color.Black, 0.08, Theme.Working) : Theme.Working, box, S(5));
                    if (g != null)
                    {
                        System.Drawing.Drawing2D.SmoothingMode before = g.SmoothingMode;
                        g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
                        using (Pen pen = new Pen(Color.White, (float)(2 * Scale)))
                        {
                            pen.StartCap = System.Drawing.Drawing2D.LineCap.Round;
                            pen.EndCap = System.Drawing.Drawing2D.LineCap.Round;
                            pen.LineJoin = System.Drawing.Drawing2D.LineJoin.Round;
                            g.DrawLines(pen, new[]
                            {
                                new PointF(box.X + (float)(4.5 * Scale), box.Y + (float)(8.5 * Scale)),
                                new PointF(box.X + (float)(7.5 * Scale), box.Y + (float)(11.5 * Scale)),
                                new PointF(box.X + (float)(12.5 * Scale), box.Y + (float)(5 * Scale)),
                            });
                        }
                        g.SmoothingMode = before;
                    }
                }
                else
                {
                    if (IsHover(choice.Id)) Draw.Fill(g, Theme.Over(t.Label, 0.06, t.Background), box, S(5));
                    Draw.Stroke(g, t.Tertiary, box, S(5), Math.Max(1, S(1)));
                }
                Draw.Text(g, choice.Title, checkFont, t.Label, new Rectangle(left + S(27), y + S(3) + (S(17) - checkFont.Height) / 2, contentWidth - S(27), checkFont.Height), Draw.Line);
                if (!string.IsNullOrEmpty(choice.Note))
                    Draw.Text(g, choice.Note, noteFont, t.Secondary, new Rectangle(left + S(27), y + S(22), contentWidth - S(27), noteFont.Height), Draw.Line);
                if (HasFocus(choice.Id)) Draw.FocusRing(g, t, box, S(5), Scale);
                y += rowH + S(6);
            }

            // Done.
            y += S(12);
            Font doneFont = Fonts.Ui(13, true, Scale);
            string done = Returning ? "Lovely" : "Let’s begin";
            Size doneSize = Draw.Measure(done, doneFont);
            int doneW = Math.Max(S(110), doneSize.Width + S(32)), doneH = S(28);
            Rectangle button = new Rectangle(left + contentWidth - doneW, y, doneW, doneH);
            AddHot("done", button, done, null, true);
            Color fill = Theme.Over(Theme.Working, IsPressed("done") ? 0.30 : IsHover("done") ? 0.22 : 0.14, t.Background);
            Draw.Fill(g, fill, button, doneH / 2f);
            Draw.Text(g, done, doneFont, Theme.Working, new Rectangle(button.X + (doneW - doneSize.Width) / 2, button.Y + (doneH - doneSize.Height) / 2, doneSize.Width + 1, doneSize.Height), Draw.Line);
            if (HasFocus("done")) Draw.FocusRing(g, t, button, doneH / 2f, Scale);
            y += doneH + S(20);
            return new Size(S(WidthDips), y);
        }
    }

    /// The welcome card's window: an ordinary window with Rick's icon,
    /// centred on the screen he's on, in the app theme.
    internal sealed class WelcomeForm : DrawnForm
    {
        private readonly WelcomeView welcome = new WelcomeView();

        public WelcomeForm()
        {
            View = welcome;
            FormBorderStyle = FormBorderStyle.FixedSingle;
            MaximizeBox = false;
            MinimizeBox = false;
            ShowInTaskbar = true;
            StartPosition = FormStartPosition.Manual;
            Text = "Rick";
        }

        public WelcomeView WelcomeView { get { return welcome; } }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            WindowLook.Apply(Handle, welcome.Theme.Dark, false);
        }

        /// Centred on the monitor holding `near`, sized for its DPI.
        public void Open(Point near)
        {
            Screen screen = Screen.FromPoint(near);
            Rectangle work = screen.WorkingArea;
            Point center = new Point(work.X + work.Width / 2, work.Y + work.Height / 2);
            welcome.Scale = Native.DpiAt(center.X, center.Y) / 96.0;
            Location = new Point(work.X + work.Width / 4, work.Y + work.Height / 6);
            CreateHandle();
            Fit(true);
            Show();
            WindowLook.SetIcon(this, WindowLook.DpiOf(Handle, center));
            WindowLook.Raise(this);
        }

        public void Fit(bool center)
        {
            Size size = welcome.Layout(null, welcome.PixelWidth);
            Rectangle work = Screen.FromHandle(Handle).WorkingArea;
            ClientSize = new Size(size.Width, Math.Min(size.Height, work.Height - S(60)));
            if (center)
                Location = new Point(work.X + (work.Width - Width) / 2, work.Y + Math.Max(0, (work.Height - Height) / 2));
            Invalidate();
        }

        private int S(double dips) { return (int)Math.Round(dips * welcome.Scale); }

        protected override void EnterWithoutFocus()
        {
            Close();
        }

        protected override void WndProc(ref Message m)
        {
            if (m.Msg == WindowLook.WM_DPICHANGED)
            {
                int dpi = m.WParam.ToInt32() & 0xFFFF;
                welcome.Scale = dpi / 96.0;
                Rectangle suggested = WindowLook.SuggestedRect(m.LParam);
                Location = suggested.Location;
                Fit(false);
                WindowLook.SetIcon(this, dpi);
                m.Result = IntPtr.Zero;
                return;
            }
            base.WndProc(ref m);
        }
    }
}
