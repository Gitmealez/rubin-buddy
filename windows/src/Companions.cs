// The small things that travel with him, each in a click-through layered
// window of its own like the Mac's child windows: his helpers (one little
// apprentice in a Claude-orange cap per running subagent, up to four, then
// "+n"), the candle for a quiet sit, and the puff of dust a charged jump
// leaves behind.

using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;

namespace Rick
{
    /// A layered, click-through window and the buffer drawn into it.
    internal sealed class Companion
    {
        public readonly LayeredForm Form = new LayeredForm(true);
        public bool Shown;
        public int X;
        public int Y;
        public int Width;
        public int Height;
        public int[] Buffer;

        public void Present(int[] pixels, int w, int h, int x, int y)
        {
            if (!Form.IsHandleCreated)
            {
                Form.Bounds = new Rectangle(x, y, Math.Max(1, w), Math.Max(1, h));
                IntPtr created = Form.Handle;
            }
            Form.Present(pixels, w, h, x, y);
            X = x;
            Y = y;
            Width = w;
            Height = h;
        }

        /// On screen, just below him in the stacking order.
        public void Show(IntPtr him)
        {
            if (!Form.IsHandleCreated) return;
            if (!Shown)
            {
                Form.Show();
                Shown = true;
            }
            Form.KeepBelow(him);
        }

        public void Hide()
        {
            if (!Shown) return;
            Form.Hide();
            Shown = false;
        }

        public void MoveTo(int x, int y)
        {
            if (x == X && y == Y) return;
            X = x;
            Y = y;
            Form.MoveQuietly(x, y);
        }
    }

    /// The Mac's HelpersView: the helper animation's frames, each a full
    /// canvas with the figure in its bottom-left corner, drawn side by side on
    /// his ground line, each a little out of step with the others.
    internal sealed class HelpersArt
    {
        public const int ShownMax = 4;
        private readonly List<Frame> frames;
        private readonly int columns;      // sprite canvas width
        private readonly int rows;         // sprite canvas height
        private readonly int low;          // the figure's columns, found from the art
        private readonly int high;
        private readonly int[] phaseFrame = new int[ShownMax];
        private readonly int[] phaseTicks = new int[ShownMax];
        private int phases;
        private int count;
        private int[] text;
        private int textWidth;
        private int textHeight;
        private int textFor = -1;
        private int textPixel;

        public HelpersArt(SpriteSet sprites)
        {
            columns = sprites.Width;
            rows = sprites.Height;
            Animation helper;
            frames = sprites.Animations.TryGetValue("helper", out helper) ? helper.Frames : new List<Frame>();
            int lo = int.MaxValue, hi = int.MinValue;
            foreach (Frame frame in frames)
            {
                for (int y = 0; y < rows; y++)
                {
                    for (int x = 0; x < columns; x++)
                    {
                        if (((frame.Pixels[y * columns + x] >> 24) & 0xFF) == 0) continue;
                        if (x < lo) lo = x;
                        if (x > hi) hi = x;
                    }
                }
            }
            if (lo > hi) { lo = 0; hi = 10; }
            low = lo;
            high = hi;
        }

        public bool HasArt { get { return frames.Count > 0; } }
        public int Count { get { return count; } }
        public int Shown { get { return Math.Min(count, ShownMax); } }

        /// One helper plus a pixel of air.
        public int HelperWidth(int pixel) { return (high - low + 2) * pixel; }

        public int NeededWidth(int pixel)
        {
            return Shown * HelperWidth(pixel) + (count > ShownMax ? 8 * pixel : 0);
        }

        public void SetCount(int value)
        {
            count = Math.Max(0, value);
            // Each newcomer starts a little out of step, so they never bob in unison.
            while (phases < Shown && frames.Count > 0)
            {
                phaseFrame[phases] = (phases * 2 + 1) % frames.Count;
                phaseTicks[phases] = phases * 5;
                phases++;
            }
            if (phases > Shown) phases = Shown;
        }

        /// One 1/30 s tick; true when any of them changed frame.
        public bool Step()
        {
            if (frames.Count == 0) return false;
            bool changed = false;
            for (int i = 0; i < phases; i++)
            {
                phaseTicks[i]++;
                if (phaseTicks[i] >= Math.Max(1, frames[phaseFrame[i] % frames.Count].Hold))
                {
                    phaseTicks[i] = 0;
                    phaseFrame[i] = (phaseFrame[i] + 1) % frames.Count;
                    changed = true;
                }
            }
            return changed;
        }

        /// Drawn right to left from his side when `growsLeft`, so the first
        /// helper stands closest to him; "+3", small, at the far end.
        public int[] Render(int pixel, double scale, bool growsLeft, int[] reuse, out int width, out int height)
        {
            width = Math.Max(1, NeededWidth(pixel));
            height = rows * pixel;
            int[] output = reuse != null && reuse.Length == width * height ? reuse : new int[width * height];
            Array.Clear(output, 0, output.Length);
            if (frames.Count == 0) return output;
            int helperWidth = HelperWidth(pixel);
            for (int i = 0; i < Shown; i++)
            {
                Frame frame = frames[i < phases ? phaseFrame[i] % frames.Count : 0];
                int offset = i * helperWidth;
                int left = growsLeft ? width - offset - helperWidth + pixel : offset;
                for (int y = 0; y < rows; y++)
                {
                    for (int c = low; c <= high; c++)
                    {
                        int color = frame.Pixels[y * columns + c];
                        if (((color >> 24) & 0xFF) == 0) continue;
                        Painter.Fill(output, width, left + (c - low) * pixel, y * pixel, pixel, pixel, color);
                    }
                }
            }
            if (count > ShownMax)
            {
                int more = count - ShownMax;
                if (text == null || textFor != more || textPixel != pixel) MakeText(more, pixel, scale);
                int tx = growsLeft ? 0 : width - textWidth;
                int ty = height - pixel * 6 - textHeight;
                Pixels.Composite(output, width, height, text, textWidth, textHeight, tx, ty);
            }
            return output;
        }

        private void MakeText(int more, int pixel, double scale)
        {
            textFor = more;
            textPixel = pixel;
            string label = "+" + more;
            float size = (float)Math.Max(10 * scale, pixel * 3);
            using (Font font = new Font("Segoe UI", size, FontStyle.Bold, GraphicsUnit.Pixel))
            using (Bitmap probe = new Bitmap(1, 1, PixelFormat.Format32bppArgb))
            using (Graphics measure = Graphics.FromImage(probe))
            {
                SizeF extent = measure.MeasureString(label, font, PointF.Empty, StringFormat.GenericTypographic);
                textWidth = Math.Max(1, (int)Math.Ceiling(extent.Width) + 2);
                textHeight = Math.Max(1, (int)Math.Ceiling(extent.Height) + 2);
                using (Bitmap bitmap = new Bitmap(textWidth, textHeight, PixelFormat.Format32bppArgb))
                {
                    using (Graphics g = Graphics.FromImage(bitmap))
                    using (SolidBrush brush = new SolidBrush(System.Drawing.Color.FromArgb(Painter.Working)))
                    {
                        g.Clear(System.Drawing.Color.Transparent);
                        g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
                        g.SmoothingMode = SmoothingMode.AntiAlias;
                        g.DrawString(label, font, brush, 1, 1, StringFormat.GenericTypographic);
                    }
                    text = Pixels.FromBitmap(bitmap);
                }
            }
        }
    }
}
