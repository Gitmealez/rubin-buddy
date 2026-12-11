// The speech bubble: warm paper, dark ink, bevelled corners and a tail, the
// same shape the Mac draws. Its own click-through layered window, so it is
// never in the way of anything.

using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;

namespace Rick
{
    internal sealed class BubbleLayout
    {
        public string Text;
        public float FontPixels;
        public int Pixel;          // one bubble "pixel", in screen pixels
        public int Tail;           // tail depth
        public int Width;
        public int Height;
        public int TextWidth;
        public int TextHeight;
        public double Scale;       // monitor DPI / 96
    }

    internal sealed class BubblePlacement
    {
        public int X;
        public int Y;
        public bool TailDown;
        public int TailX;
    }

    internal sealed class Bubble
    {
        public static readonly Color Paper = Color.FromArgb(0xF6, 0xF3, 0xEC);  // beard white
        public static readonly Color InkColor = Color.FromArgb(0x17, 0x12, 0x0F);  // outline
        private const double MaxTextWidth = 260;  // DIPs
        /// DIPs: Settings > Text Size (13, 15, 18 or 22), 15 like the Mac's default.
        public static double TextSize = 15;

        private readonly LayeredForm form = new LayeredForm(true);
        private DateTime hideAt = DateTime.MaxValue;
        private bool visible;
        private BubbleLayout layout;
        private int[] lastPixels;
        private BubblePlacement lastPlacement;

        public bool IsVisible { get { return visible; } }

        public void Show(string text, Rectangle speaker, Rectangle workArea, double scale, int spritePixel, double seconds)
        {
            layout = Measure(text, scale, spritePixel);
            BubblePlacement placement = Place(layout, speaker, workArea);
            int w, h;
            lastPixels = Render(layout, placement, out w, out h);
            lastPlacement = placement;
            if (!form.IsHandleCreated)
            {
                form.Bounds = new Rectangle(placement.X, placement.Y, w, h);
                IntPtr unused = form.Handle;
            }
            form.Present(lastPixels, w, h, placement.X, placement.Y);
            if (!visible)
            {
                form.Show();
                visible = true;
            }
            form.KeepOnTop();
            hideAt = DateTime.UtcNow.AddSeconds(seconds > 0 ? seconds : ReadingTime(text));
        }

        public void Hide()
        {
            hideAt = DateTime.MaxValue;
            if (!visible) return;
            visible = false;
            form.Hide();
        }

        /// Called every tick.
        public void Tick()
        {
            if (visible && DateTime.UtcNow >= hideAt) Hide();
        }

        /// Dense scripts read slower than their length suggests (one CJK
        /// ideograph is a whole word), so those linger 14-20 s; the rest 3-9 s.
        public static double ReadingTime(string text)
        {
            bool dense = false;
            foreach (char c in text)
            {
                if ((c >= 0x3400 && c <= 0x9FFF) || (c >= 0x3040 && c <= 0x30FF) || (c >= 0xAC00 && c <= 0xD7AF))
                {
                    dense = true;
                    break;
                }
            }
            double characters = text.Length;
            return dense
                ? Math.Min(20.0, Math.Max(14.0, 3.0 + characters * 0.2))
                : Math.Min(9.0, Math.Max(3.0, 2.0 + characters * 0.07));
        }

        private static Font MakeFont(float pixels)
        {
            Font font = new Font("Georgia", pixels, FontStyle.Regular, GraphicsUnit.Pixel);
            if (font.Name != "Georgia")
            {
                font.Dispose();
                font = new Font("Segoe UI", pixels, FontStyle.Regular, GraphicsUnit.Pixel);
            }
            return font;
        }

        private static StringFormat Format()
        {
            StringFormat format = new StringFormat(StringFormat.GenericTypographic);
            format.Alignment = StringAlignment.Center;
            format.LineAlignment = StringAlignment.Near;
            format.Trimming = StringTrimming.None;
            return format;
        }

        public static BubbleLayout Measure(string text, double scale, int spritePixel)
        {
            BubbleLayout layout = new BubbleLayout();
            layout.Text = text;
            layout.Scale = scale;
            // Mac: min(sprite pixel, 2) points; here the same in DIPs.
            double spriteDips = spritePixel / scale;
            layout.Pixel = Math.Max(1, (int)Math.Round(Math.Min(spriteDips, 2.0) * scale, MidpointRounding.AwayFromZero));
            layout.Tail = layout.Pixel * 3;
            layout.FontPixels = (float)(TextSize * scale);
            using (Font font = MakeFont(layout.FontPixels))
            using (Bitmap probe = new Bitmap(1, 1, PixelFormat.Format32bppArgb))
            using (Graphics g = Graphics.FromImage(probe))
            using (StringFormat format = Format())
            {
                g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
                SizeF size = g.MeasureString(text, font, new SizeF((float)(MaxTextWidth * scale), 4000f), format);
                layout.TextWidth = (int)Math.Ceiling(size.Width) + 1;
                layout.TextHeight = (int)Math.Ceiling(size.Height);
            }
            int padX = layout.Pixel * 3;
            int padY = layout.Pixel * 2;
            layout.Width = layout.TextWidth + padX * 2 + layout.Pixel * 2;
            layout.Height = layout.TextHeight + padY * 2 + layout.Pixel * 2 + layout.Tail;
            return layout;
        }

        /// Above his head if there's room, else below; tail pointing at him.
        public static BubblePlacement Place(BubbleLayout layout, Rectangle speaker, Rectangle area)
        {
            BubblePlacement p = new BubblePlacement();
            int gap = layout.Pixel;
            int margin = (int)Math.Round(4 * layout.Scale);
            p.TailDown = true;
            p.Y = speaker.Top - layout.Height - gap;
            if (p.Y < area.Top)
            {
                p.TailDown = false;
                p.Y = speaker.Bottom + gap;
            }
            int mid = speaker.Left + speaker.Width / 2;
            p.X = mid - layout.Width / 2;
            p.X = Math.Min(Math.Max(p.X, area.Left + margin), area.Right - layout.Width - margin);
            p.TailX = mid - p.X;
            return p;
        }

        public static int[] Render(BubbleLayout layout, BubblePlacement placement, out int width, out int height)
        {
            width = layout.Width;
            height = layout.Height;
            int p = layout.Pixel;
            float tail = layout.Tail;
            float cut = p * 3;  // soft bevel that keeps the pixel character
            float w = width, h = height;
            bool down = placement.TailDown;
            float bodyTop = down ? 0 : tail;
            float bodyBottom = down ? h - tail : h;
            float baseY = down ? bodyBottom : bodyTop;  // the edge the tail leaves from
            float farY = down ? bodyTop : bodyBottom;
            float tipY = down ? h : 0;
            float step = down ? -cut : cut;
            float tx = Math.Min(Math.Max(placement.TailX, cut + p * 2), w - cut - p * 2);

            // One path for bubble and tail, so the border is uniform on both.
            PointF[] outline =
            {
                new PointF(cut, baseY), new PointF(tx - p * 2, baseY), new PointF(tx, tipY),
                new PointF(tx + p * 2, baseY), new PointF(w - cut, baseY), new PointF(w, baseY + step),
                new PointF(w, farY - step), new PointF(w - cut, farY), new PointF(cut, farY),
                new PointF(0, farY - step), new PointF(0, baseY + step),
            };

            using (Bitmap bitmap = new Bitmap(width, height, PixelFormat.Format32bppArgb))
            {
                using (Graphics g = Graphics.FromImage(bitmap))
                using (GraphicsPath path = new GraphicsPath())
                using (SolidBrush paper = new SolidBrush(Paper))
                using (SolidBrush ink = new SolidBrush(InkColor))
                using (Font font = MakeFont(layout.FontPixels))
                using (StringFormat format = Format())
                {
                    g.Clear(Color.Transparent);
                    g.SmoothingMode = SmoothingMode.AntiAlias;
                    g.PixelOffsetMode = PixelOffsetMode.Half;
                    path.AddPolygon(outline);
                    g.FillPath(paper, path);
                    // Stroked at twice the width against the path's own clip:
                    // the border lands inside, the same thickness everywhere.
                    float border = (float)Math.Max(1.0, Math.Round(layout.Scale));
                    g.SetClip(path);
                    using (Pen pen = new Pen(InkColor, border * 2))
                    {
                        pen.LineJoin = LineJoin.Miter;
                        g.DrawPath(pen, path);
                    }
                    g.ResetClip();

                    g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
                    float bodyHeight = bodyBottom - bodyTop;
                    RectangleF box = new RectangleF(
                        (w - layout.TextWidth) / 2f,
                        bodyTop + (bodyHeight - layout.TextHeight) / 2f,
                        layout.TextWidth, layout.TextHeight + 2);
                    g.DrawString(layout.Text, font, ink, box, format);
                }
                return Pixels.FromBitmap(bitmap);
            }
        }
    }
}
