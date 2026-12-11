// Kept thoughts (2.0): the Saved thoughts window, and his thought as a
// picture to share, the Mac's thoughtPicture: the line in Georgia on warm
// paper, him standing beside it, and where he lives.

using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.IO;
using System.Windows.Forms;

namespace Rick
{
    internal static class ThoughtPicture
    {
        /// 1000 x 650 points, drawn at twice that for sharp sharing.
        public static Bitmap Render(string text, SpriteSet sprites, int[] pose)
        {
            const int scale = 2;
            Bitmap bitmap = new Bitmap(1000 * scale, 650 * scale, PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(bitmap))
            using (SolidBrush paper = new SolidBrush(Theme.Paper))
            using (SolidBrush ink = new SolidBrush(Theme.Ink))
            using (SolidBrush faint = new SolidBrush(Color.FromArgb(178, Theme.Ink)))
            using (StringFormat format = new StringFormat(StringFormat.GenericTypographic))
            {
                g.FillRectangle(paper, 0, 0, bitmap.Width, bitmap.Height);
                g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
                g.SmoothingMode = SmoothingMode.AntiAlias;
                format.Trimming = StringTrimming.Word;
                string quote = "“" + text + "”";
                string family = Fonts.Georgia(10, 1).Name;
                float size = 38;
                while (size > 16)
                {
                    using (Font font = new Font(family, size * scale, FontStyle.Regular, GraphicsUnit.Pixel))
                    {
                        SizeF needed = g.MeasureString(quote, font, 690 * scale, format);
                        if (needed.Height <= 330 * scale) break;
                    }
                    size -= 2;
                }
                using (Font font = new Font(family, size * scale, FontStyle.Regular, GraphicsUnit.Pixel))
                    g.DrawString(quote, font, ink, new RectangleF(80 * scale, 110 * scale, 710 * scale, 330 * scale), format);

                if (pose != null && sprites != null)
                {
                    int pixel = 104 * scale / sprites.Width;
                    int tall = sprites.Height * pixel;
                    Draw.Sprite(g, pose, sprites.Width, sprites.Height, 810 * scale, 650 * scale - 90 * scale - tall, pixel);
                }
                string ui = Fonts.Ui(10, false, 1).Name;
                using (Font line = new Font(ui, 20 * scale, FontStyle.Regular, GraphicsUnit.Pixel))
                    g.DrawString("A little company for the work.", line, ink, 80 * scale, 512 * scale, format);
                using (Font site = new Font(ui, 17 * scale, FontStyle.Regular, GraphicsUnit.Pixel))
                    g.DrawString("rick-buddy.netlify.app", site, faint, 80 * scale, 551 * scale, format);
            }
            return bitmap;
        }

        /// As a PNG and as a plain bitmap, so anything that takes a picture can paste it.
        public static bool Copy(Bitmap picture)
        {
            try
            {
                DataObject data = new DataObject();
                MemoryStream png = new MemoryStream();
                picture.Save(png, ImageFormat.Png);
                data.SetData("PNG", false, png);
                using (Bitmap opaque = new Bitmap(picture.Width, picture.Height, PixelFormat.Format24bppRgb))
                {
                    using (Graphics g = Graphics.FromImage(opaque)) g.DrawImageUnscaled(picture, 0, 0);
                    data.SetData(DataFormats.Bitmap, true, new Bitmap(opaque));
                }
                Clipboard.SetDataObject(data, true, 5, 100);
                return true;
            }
            catch (Exception e)
            {
                Log.Write("copy picture: " + e.Message);
                return false;
            }
        }

        public static bool CopyText(string text)
        {
            try
            {
                Clipboard.SetDataObject(new DataObject(DataFormats.UnicodeText, text), true, 5, 100);
                return true;
            }
            catch (Exception e)
            {
                Log.Write("copy text: " + e.Message);
                return false;
            }
        }
    }

    /// The kept thoughts, newest first, each on paper with Copy text, Copy
    /// picture and Remove.
    internal sealed class ThoughtsView : DrawnView
    {
        public List<string> Thoughts = new List<string>();
        public int ScrollY;
        /// "Copied" for a moment on the button just used.
        public string Done;

        public override Size Layout(Graphics g, int width)
        {
            Hots.Clear();
            Theme t = Theme;
            int pad = S(20);
            int contentWidth = width - 2 * pad;
            int y = pad - ScrollY;
            if (Thoughts.Count == 0)
            {
                Font empty = Fonts.Ui(13, false, Scale);
                string text = "A thought worth keeping will find you. Choose Keep in Rick’s panel, or Keep This Thought in his menu.";
                int h = Draw.WrappedHeight(text, empty, contentWidth);
                Draw.Text(g, text, empty, t.Secondary, new Rectangle(pad, y, contentWidth, h), Draw.Wrap);
                return new Size(width, h + 2 * pad);
            }
            Font georgia = Fonts.Georgia(17, Scale);
            Font button = Fonts.Ui(12, false, Scale);
            for (int i = 0; i < Thoughts.Count; i++)
            {
                string text = Thoughts[i];
                int textW = contentWidth - S(32);
                int textH = Draw.WrappedHeight(text, georgia, textW);
                int cardH = S(14) + textH + S(10) + S(26) + S(12);
                Rectangle card = new Rectangle(pad, y, contentWidth, cardH);
                Draw.Fill(g, t.Card, card, S(12));
                Draw.Text(g, text, georgia, t.Label, new Rectangle(pad + S(16), y + S(14), textW, textH), Draw.Wrap);
                int bx = pad + S(16) - S(8);
                int by = y + S(14) + textH + S(10);
                string preview = text.Length > 40 ? text.Substring(0, 39) + "…" : text;
                bx = Button(g, "copy:" + i, Done == "copy:" + i ? "Copied" : "Copy text", "Copy text: " + preview, button, bx, by) + S(4);
                bx = Button(g, "picture:" + i, Done == "picture:" + i ? "Copied" : "Copy picture", "Copy picture: " + preview, button, bx, by) + S(4);
                Button(g, "remove:" + i, "Remove", "Remove: " + preview, button, bx, by);
                y += cardH + S(12);
            }
            return new Size(width, y + ScrollY - S(12) + pad);
        }

        private int Button(Graphics g, string action, string text, string name, Font font, int x, int y)
        {
            Theme t = Theme;
            Size size = Draw.Measure(text, font);
            Rectangle r = new Rectangle(x, y, size.Width + S(16), S(26));
            AddHot(action, r, name, null, true);
            if (IsHover(action) || IsPressed(action))
                Draw.Fill(g, Theme.Over(t.Label, IsPressed(action) ? 0.12 : 0.07, t.Card), r, S(7));
            Draw.Text(g, text, font, IsHover(action) ? t.Label : t.Secondary,
                new Rectangle(r.X + S(8), r.Y + (r.Height - size.Height) / 2, size.Width + 1, size.Height), Draw.Line);
            if (HasFocus(action)) Draw.FocusRing(g, t, r, S(7), Scale);
            return r.Right;
        }
    }

    internal sealed class ThoughtsForm : DrawnForm
    {
        private readonly ThoughtsView thoughts = new ThoughtsView();
        private int contentHeight;

        public ThoughtsForm()
        {
            View = thoughts;
            FormBorderStyle = FormBorderStyle.Sizable;
            MaximizeBox = false;
            MinimizeBox = true;
            ShowInTaskbar = true;
            StartPosition = FormStartPosition.Manual;
            Text = "Saved thoughts";
        }

        public ThoughtsView ThoughtsView { get { return thoughts; } }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            WindowLook.Apply(Handle, thoughts.Theme.Dark, false);
        }

        public void Open(Point near)
        {
            Rectangle work = Screen.FromPoint(near).WorkingArea;
            Point center = new Point(work.X + work.Width / 2, work.Y + work.Height / 2);
            thoughts.Scale = Native.DpiAt(center.X, center.Y) / 96.0;
            Location = new Point(work.X + work.Width / 3, work.Y + work.Height / 5);
            CreateHandle();
            ClientSize = new Size(S(440), S(460));
            MinimumSize = new Size(S(360), S(260));
            Location = new Point(work.X + (work.Width - Width) / 2, work.Y + Math.Max(0, (work.Height - Height) / 2));
            Refit();
            Show();
            WindowLook.SetIcon(this, WindowLook.DpiOf(Handle, center));
            WindowLook.Raise(this);
        }

        private int S(double dips) { return (int)Math.Round(dips * thoughts.Scale); }

        /// The list changed or the window did: keep the scroll in range.
        public void Refit()
        {
            int scroll = thoughts.ScrollY;
            thoughts.ScrollY = 0;
            contentHeight = thoughts.Layout(null, ClientSize.Width).Height;
            thoughts.ScrollY = Math.Max(0, Math.Min(scroll, contentHeight - ClientSize.Height));
            thoughts.Layout(null, ClientSize.Width);
            Invalidate();
        }

        protected override void OnResize(EventArgs e)
        {
            base.OnResize(e);
            if (IsHandleCreated) Refit();
        }

        protected override void OnMouseWheel(MouseEventArgs e)
        {
            base.OnMouseWheel(e);
            ScrollBy(-e.Delta * S(48) / 120);
        }

        private void ScrollBy(int pixels)
        {
            int max = Math.Max(0, contentHeight - ClientSize.Height);
            int next = Math.Max(0, Math.Min(max, thoughts.ScrollY + pixels));
            if (next == thoughts.ScrollY) return;
            thoughts.ScrollY = next;
            Invalidate();
        }

        protected override void PaintView(Graphics g)
        {
            base.PaintView(g);
            // Keep the focused button in view.
            Hot focused = thoughts.Find(thoughts.Focused);
            if (thoughts.ShowFocus && focused != null)
            {
                if (focused.Rect.Bottom > ClientSize.Height - S(8)) { ScrollBy(focused.Rect.Bottom - ClientSize.Height + S(20)); }
                else if (focused.Rect.Top < S(8)) { ScrollBy(focused.Rect.Top - S(20)); }
            }
            int max = contentHeight - ClientSize.Height;
            if (max > 0)
            {
                // A thin scroll indicator on the right.
                int trackH = ClientSize.Height - S(8);
                int thumbH = Math.Max(S(24), trackH * ClientSize.Height / contentHeight);
                int thumbY = S(4) + (trackH - thumbH) * thoughts.ScrollY / max;
                Draw.Fill(g, Theme.Over(thoughts.Theme.Label, 0.25, thoughts.Theme.Background),
                    new Rectangle(ClientSize.Width - S(7), thumbY, S(3), thumbH), S(1.5));
            }
        }

        protected override bool ProcessCmdKey(ref Message msg, Keys keyData)
        {
            switch (keyData)
            {
                case Keys.PageDown: ScrollBy(ClientSize.Height - S(40)); return true;
                case Keys.PageUp: ScrollBy(-(ClientSize.Height - S(40))); return true;
                case Keys.Home: ScrollBy(-contentHeight); return true;
                case Keys.End: ScrollBy(contentHeight); return true;
            }
            return base.ProcessCmdKey(ref msg, keyData);
        }

        protected override void WndProc(ref Message m)
        {
            if (m.Msg == WindowLook.WM_DPICHANGED)
            {
                int dpi = m.WParam.ToInt32() & 0xFFFF;
                thoughts.Scale = dpi / 96.0;
                Rectangle suggested = WindowLook.SuggestedRect(m.LParam);
                MinimumSize = new Size(S(360), S(260));
                Bounds = suggested;
                Refit();
                WindowLook.SetIcon(this, dpi);
                m.Result = IntPtr.Zero;
                return;
            }
            base.WndProc(ref m);
        }
    }
}
