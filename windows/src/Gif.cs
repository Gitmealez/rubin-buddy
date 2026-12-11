// Save a GIF of Rick (2.0): a few seconds of him for sharing, the Mac's
// writeGIF: breathing, the glint, the charge, a spinning jump, the landing, a
// fist in the air, in whatever he's wearing. An animated GIF89a with each
// frame held exactly as long as on screen, on a transparent background.

using System;
using System.Collections.Generic;
using System.IO;

namespace Rick
{
    internal sealed class GifFrame
    {
        public int[] Pixels;   // ARGB, Width x Height
        public int Hold;       // in 1/30 s ticks
    }

    internal static class RickGif
    {
        public const int Scale = 6;
        /// Rows of sky above him, for the jump.
        public const int Lift = 22;

        /// The same sequence as the Mac.
        public static List<GifFrame> Frames(SpriteSet sprites, string outfit, out int width, out int height)
        {
            width = sprites.Width * Scale;
            height = (sprites.Height + Lift) * Scale;
            List<GifFrame> steps = new List<GifFrame>();
            int w = width, h = height;
            Action<string, int> add = delegate(string name, int holdCap)
            {
                Animation animation;
                if (!sprites.Animations.TryGetValue(name, out animation)) return;
                foreach (Frame frame in animation.Frames)
                    steps.Add(Make(sprites, frame.Wearing(outfit), Math.Min(frame.Hold, holdCap), 0, w, h));
            };
            add("idle", 60);
            add("idle", 60);
            add("glint", 60);
            add("charge", 8);
            Animation flip;
            if (sprites.Animations.TryGetValue("flip", out flip) && flip.Frames.Count == 5)
            {
                for (int i = 0; i <= 9; i++)
                {
                    double t = i / 9.0;
                    int up = (int)Math.Round(4 * (Lift - 2) * t * (1 - t), MidpointRounding.AwayFromZero);
                    steps.Add(Make(sprites, flip.Frames[i == 0 ? 0 : 1 + i % 4].Wearing(outfit), 2, up, w, h));
                }
            }
            add("land", 60);
            add("fistpump", 60);
            add("idle", 60);
            return steps;
        }

        private static GifFrame Make(SpriteSet sprites, int[] pixels, int hold, int up, int width, int height)
        {
            int[] canvas = new int[width * height];
            int top = (Lift - up) * Scale;
            for (int y = 0; y < sprites.Height; y++)
            {
                for (int x = 0; x < sprites.Width; x++)
                {
                    int c = pixels[y * sprites.Width + x];
                    if (((c >> 24) & 0xFF) == 0) continue;
                    Painter.Fill(canvas, width, x * Scale, top + y * Scale, Scale, Scale, c);
                }
            }
            GifFrame frame = new GifFrame();
            frame.Pixels = canvas;
            frame.Hold = Math.Max(1, hold);
            return frame;
        }

        public static bool Write(string path, SpriteSet sprites, string outfit)
        {
            int width, height;
            List<GifFrame> frames = Frames(sprites, outfit, out width, out height);
            if (frames.Count == 0) return false;
            byte[] gif = GifWriter.Encode(frames, width, height);
            string temp = path + ".tmp";
            File.WriteAllBytes(temp, gif);
            if (File.Exists(path)) File.Delete(path);
            File.Move(temp, path);
            return true;
        }
    }

    /// GIF89a: one global palette, index 0 transparent, every frame the full
    /// canvas and cleared after (disposal 2), looping forever.
    internal static class GifWriter
    {
        public static byte[] Encode(List<GifFrame> frames, int width, int height)
        {
            // Pixel art has few colours. Soft pixels (his pale halo) are
            // flattened onto paper; the faint ground shadow is left out, since
            // a GIF pixel is either there or not.
            List<int> palette = new List<int>();
            palette.Add(0);
            Dictionary<int, byte> index = new Dictionary<int, byte>();
            List<byte[]> indexed = new List<byte[]>();
            foreach (GifFrame frame in frames)
            {
                byte[] data = new byte[width * height];
                for (int i = 0; i < frame.Pixels.Length; i++)
                {
                    int c = frame.Pixels[i];
                    int a = (c >> 24) & 0xFF;
                    if (a < 128) continue;
                    int rgb = Flatten(c) & 0xFFFFFF;
                    byte slot;
                    if (!index.TryGetValue(rgb, out slot))
                    {
                        if (palette.Count < 256)
                        {
                            slot = (byte)palette.Count;
                            palette.Add(rgb);
                        }
                        else
                        {
                            slot = Nearest(palette, rgb);
                        }
                        index[rgb] = slot;
                    }
                    data[i] = slot;
                }
                indexed.Add(data);
            }

            MemoryStream output = new MemoryStream();
            BinaryWriter w = new BinaryWriter(output);
            w.Write(new[] { (byte)'G', (byte)'I', (byte)'F', (byte)'8', (byte)'9', (byte)'a' });
            w.Write((ushort)width);
            w.Write((ushort)height);
            w.Write((byte)(0x80 | 0x70 | 0x07));  // global table, 8-bit colour, 256 entries
            w.Write((byte)0);                      // background: transparent slot
            w.Write((byte)0);
            for (int i = 0; i < 256; i++)
            {
                int rgb = i < palette.Count ? palette[i] : 0;
                w.Write((byte)((rgb >> 16) & 0xFF));
                w.Write((byte)((rgb >> 8) & 0xFF));
                w.Write((byte)(rgb & 0xFF));
            }
            // Loop forever.
            w.Write(new byte[] { 0x21, 0xFF, 0x0B });
            w.Write(System.Text.Encoding.ASCII.GetBytes("NETSCAPE2.0"));
            w.Write(new byte[] { 0x03, 0x01, 0x00, 0x00, 0x00 });

            // Holds are in 1/30 s; GIF counts 1/100 s. Round the running total,
            // not each frame, so the whole loop keeps time.
            double elapsed = 0;
            int written = 0;
            for (int f = 0; f < frames.Count; f++)
            {
                elapsed += frames[f].Hold * 100.0 / 30.0;
                int delay = Math.Max(2, (int)Math.Round(elapsed) - written);
                written += delay;
                w.Write(new byte[] { 0x21, 0xF9, 0x04, (byte)((2 << 2) | 0x01) });  // disposal 2, transparent
                w.Write((ushort)delay);
                w.Write((byte)0);   // transparent index
                w.Write((byte)0);
                w.Write((byte)0x2C);
                w.Write((ushort)0);
                w.Write((ushort)0);
                w.Write((ushort)width);
                w.Write((ushort)height);
                w.Write((byte)0);
                Lzw(w, indexed[f], 8);
            }
            w.Write((byte)0x3B);
            w.Flush();
            return output.ToArray();
        }

        /// Straight alpha onto paper, for the few soft pixels.
        private static int Flatten(int c)
        {
            int a = (c >> 24) & 0xFF;
            if (a == 255) return c;
            int pr = Theme.Paper.R, pg = Theme.Paper.G, pb = Theme.Paper.B;
            int r = (((c >> 16) & 0xFF) * a + pr * (255 - a)) / 255;
            int g = (((c >> 8) & 0xFF) * a + pg * (255 - a)) / 255;
            int b = ((c & 0xFF) * a + pb * (255 - a)) / 255;
            return (r << 16) | (g << 8) | b;
        }

        private static byte Nearest(List<int> palette, int rgb)
        {
            int best = 1, bestDistance = int.MaxValue;
            for (int i = 1; i < palette.Count; i++)
            {
                int dr = ((palette[i] >> 16) & 0xFF) - ((rgb >> 16) & 0xFF);
                int dg = ((palette[i] >> 8) & 0xFF) - ((rgb >> 8) & 0xFF);
                int db = (palette[i] & 0xFF) - (rgb & 0xFF);
                int d = dr * dr + dg * dg + db * db;
                if (d < bestDistance) { bestDistance = d; best = i; }
            }
            return (byte)best;
        }

        /// Variable-width LZW, as GIF wants it, in sub-blocks of 255 bytes.
        private static void Lzw(BinaryWriter w, byte[] pixels, int minCodeSize)
        {
            w.Write((byte)minCodeSize);
            int clear = 1 << minCodeSize, end = clear + 1;
            int codeSize = minCodeSize + 1, next = end + 1;
            Dictionary<int, int> table = new Dictionary<int, int>();
            List<byte> block = new List<byte>(255);
            int bits = 0, bitCount = 0;

            Action<int> emit = delegate(int code)
            {
                bits |= code << bitCount;
                bitCount += codeSize;
                while (bitCount >= 8)
                {
                    block.Add((byte)(bits & 0xFF));
                    bits >>= 8;
                    bitCount -= 8;
                    if (block.Count == 255)
                    {
                        w.Write((byte)255);
                        w.Write(block.ToArray());
                        block.Clear();
                    }
                }
            };

            emit(clear);
            int prefix = pixels.Length > 0 ? pixels[0] : 0;
            for (int i = 1; i < pixels.Length; i++)
            {
                int k = pixels[i];
                int key = (prefix << 8) | k;
                int found;
                if (table.TryGetValue(key, out found))
                {
                    prefix = found;
                    continue;
                }
                emit(prefix);
                if (next < 4096)
                {
                    table[key] = next++;
                    if (next > (1 << codeSize) && codeSize < 12) codeSize++;
                }
                else
                {
                    emit(clear);
                    table.Clear();
                    codeSize = minCodeSize + 1;
                    next = end + 1;
                }
                prefix = k;
            }
            emit(prefix);
            emit(end);
            if (bitCount > 0)
            {
                block.Add((byte)(bits & 0xFF));
                if (block.Count == 255)
                {
                    w.Write((byte)255);
                    w.Write(block.ToArray());
                    block.Clear();
                }
            }
            if (block.Count > 0)
            {
                w.Write((byte)block.Count);
                w.Write(block.ToArray());
            }
            w.Write((byte)0);
        }
    }
}
