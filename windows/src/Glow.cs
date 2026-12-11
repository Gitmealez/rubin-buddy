// While an agent works he glows a little, breathing in and out: a soft
// Claude-orange halo round his outline, the Mac's NSShadow (blur radius 1.6
// sprite pixels) done by hand. His silhouette's alpha is blurred (three box
// passes, close to a Gaussian), tinted, and laid under him in the same
// layered bitmap, so the window never changes size and his feet never move.
//
// The blur depends only on the frame, the pixel size and the mirroring, so
// it's kept for the last few frames; a change in brightness alone is one
// pass over the pixels.

using System;

namespace Rick
{
    internal sealed class GlowPainter
    {
        public static readonly int Color = Painter.ClaudeOrange;
        private const int Slots = 16;

        private readonly int[][] keyFrames = new int[Slots][];
        private readonly int[] keyPixels = new int[Slots];
        private readonly bool[] keyMirrored = new bool[Slots];
        private readonly byte[][] masks = new byte[Slots][];
        private readonly long[] used = new long[Slots];
        private long uses;
        private int[] work;
        private int[] spare;

        /// Lays the glow under what's already painted in `canvas`, at
        /// `level` (0..1, the shadow colour's alpha).
        public void Apply(int[] canvas, int w, int h, int[] frame, int pixel, bool mirrored, double level)
        {
            if (level <= 0) return;
            byte[] mask = Mask(canvas, w, h, frame, pixel, mirrored);
            int lv = (int)Math.Round(Math.Min(1, level) * 256);
            int gr = (Color >> 16) & 0xFF, gg = (Color >> 8) & 0xFF, gb = Color & 0xFF;
            int tint = Color & 0xFFFFFF;
            int n = w * h;
            for (int i = 0; i < n; i++)
            {
                int s = canvas[i];
                int sa = (s >> 24) & 0xFF;
                if (sa == 255) continue;
                int ga = (mask[i] * lv) >> 8;
                if (ga == 0) continue;
                if (sa == 0)
                {
                    canvas[i] = (ga << 24) | tint;
                    continue;
                }
                // him over the glow, both straight alpha
                int under = ga * (255 - sa) / 255;
                int oa = sa + under;
                int r = (((s >> 16) & 0xFF) * sa + gr * under) / oa;
                int g = (((s >> 8) & 0xFF) * sa + gg * under) / oa;
                int b = ((s & 0xFF) * sa + gb * under) / oa;
                canvas[i] = (oa << 24) | (r << 16) | (g << 8) | b;
            }
        }

        private byte[] Mask(int[] canvas, int w, int h, int[] frame, int pixel, bool mirrored)
        {
            uses++;
            int oldest = 0;
            for (int i = 0; i < Slots; i++)
            {
                if (keyFrames[i] == frame && keyPixels[i] == pixel && keyMirrored[i] == mirrored
                    && masks[i] != null && masks[i].Length == w * h)
                {
                    used[i] = uses;
                    return masks[i];
                }
                if (used[i] < used[oldest]) oldest = i;
            }
            byte[] mask = masks[oldest] != null && masks[oldest].Length == w * h ? masks[oldest] : new byte[w * h];
            Blur(canvas, w, h, pixel, mask);
            keyFrames[oldest] = frame;
            keyPixels[oldest] = pixel;
            keyMirrored[oldest] = mirrored;
            masks[oldest] = mask;
            used[oldest] = uses;
            return mask;
        }

        /// The canvas's alpha, blurred with sigma = 0.8 sprite pixels (NSShadow
        /// draws a blur radius r as roughly a Gaussian of sigma r/2).
        private void Blur(int[] canvas, int w, int h, int pixel, byte[] mask)
        {
            int n = w * h;
            if (work == null || work.Length != n)
            {
                work = new int[n];
                spare = new int[n];
            }
            for (int i = 0; i < n; i++) work[i] = (canvas[i] >> 24) & 0xFF;
            double sigma = 0.8 * pixel;
            int radius = Math.Max(1, (int)Math.Round((Math.Sqrt(4 * sigma * sigma + 1) - 1) / 2));
            for (int pass = 0; pass < 3; pass++)
            {
                Horizontal(work, spare, w, h, radius);
                Vertical(spare, work, w, h, radius);
            }
            for (int i = 0; i < n; i++) mask[i] = (byte)Math.Min(255, work[i]);
        }

        private static void Horizontal(int[] from, int[] to, int w, int h, int r)
        {
            int span = r * 2 + 1;
            for (int y = 0; y < h; y++)
            {
                int row = y * w;
                int sum = 0;
                for (int x = 0; x <= r && x < w; x++) sum += from[row + x];
                for (int x = 0; x < w; x++)
                {
                    to[row + x] = sum / span;
                    int add = x + r + 1, drop = x - r;
                    if (add < w) sum += from[row + add];
                    if (drop >= 0) sum -= from[row + drop];
                }
            }
        }

        private static void Vertical(int[] from, int[] to, int w, int h, int r)
        {
            int span = r * 2 + 1;
            for (int x = 0; x < w; x++)
            {
                int sum = 0;
                for (int y = 0; y <= r && y < h; y++) sum += from[y * w + x];
                for (int y = 0; y < h; y++)
                {
                    to[y * w + x] = sum / span;
                    int add = y + r + 1, drop = y - r;
                    if (add < h) sum += from[add * w + x];
                    if (drop >= 0) sum -= from[drop * w + x];
                }
            }
        }
    }
}
