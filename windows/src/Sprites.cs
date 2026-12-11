// The artwork: frames/manifest.json and its PNGs, read the same way the Mac
// reads them, plus the pixel pushing that scales them up without blur.

using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

namespace Rick
{
    internal sealed class Frame
    {
        public int[] Pixels;
        public int Hold;
        /// The same frame wearing each seasonal outfit, where his dome shows.
        public Dictionary<string, int[]> Outfits = new Dictionary<string, int[]>();

        public int[] Wearing(string outfit)
        {
            int[] dressed;
            if (outfit != null && Outfits.TryGetValue(outfit, out dressed)) return dressed;
            return Pixels;
        }
    }

    internal sealed class Animation
    {
        public List<Frame> Frames = new List<Frame>();
        /// Animation to settle into once this one finishes a cycle; null loops.
        public string Next;
        /// Where the shades sit when this animation ends: "up" or "down".
        public string Shades = "down";
        /// Where they sat when it started. Only differs for transitions.
        public string From = "down";
        public bool IsTransition;
        public bool IsInternal;
    }

    internal sealed class SpriteSet
    {
        public int Width;
        public int Height;
        /// Image rows below the ground line his feet stand on.
        public int Baseline = 2;
        /// Image rows above his head kept clear for marks and hats.
        public int Headroom = 1;
        public readonly Dictionary<string, Animation> Animations = new Dictionary<string, Animation>();
        public int[] MenuIcon;
        public int MenuIconSize;

        public static SpriteSet Load(string dir)
        {
            string manifestPath = Path.Combine(dir, "manifest.json");
            JObject root = Json.Parse(File.ReadAllText(manifestPath, Encoding.UTF8)) as JObject;
            if (root == null) throw new InvalidDataException("malformed manifest.json");
            SpriteSet set = new SpriteSet();
            double number;
            if (!root.TryGetNumber("width", out number)) throw new InvalidDataException("manifest.json has no width");
            set.Width = (int)number;
            if (!root.TryGetNumber("height", out number)) throw new InvalidDataException("manifest.json has no height");
            set.Height = (int)number;
            if (root.TryGetNumber("baseline", out number)) set.Baseline = (int)number;
            if (root.TryGetNumber("headroom", out number)) set.Headroom = (int)number;
            JObject animations = root.Get("animations") as JObject;
            if (animations == null) throw new InvalidDataException("manifest.json has no animations");

            foreach (string name in animations.Keys)
            {
                JObject spec = animations.Get(name) as JObject;
                List<object> frames = spec == null ? null : spec.Get("frames") as List<object>;
                if (frames == null) throw new InvalidDataException(name + ": no frames");
                Animation animation = new Animation();
                foreach (object item in frames)
                {
                    JObject entry = item as JObject;
                    if (entry == null) throw new InvalidDataException(name + ": bad frame");
                    string file = entry.GetString("file");
                    double hold;
                    if (file == null || !entry.TryGetNumber("hold", out hold)) throw new InvalidDataException(name + ": bad frame");
                    Frame frame = new Frame();
                    frame.Pixels = LoadPixels(Path.Combine(dir, file), set.Width, set.Height);
                    frame.Hold = (int)hold;
                    JObject outfits = entry.Get("outfits") as JObject;
                    if (outfits != null)
                    {
                        foreach (string outfit in outfits.Keys)
                        {
                            string outfitFile = outfits.GetString(outfit);
                            if (outfitFile == null) continue;
                            try { frame.Outfits[outfit] = LoadPixels(Path.Combine(dir, outfitFile), set.Width, set.Height); }
                            catch (Exception) { }  // a missing hat is not a missing Rick
                        }
                    }
                    animation.Frames.Add(frame);
                }
                string shades = spec.GetString("shades") ?? "down";
                animation.Next = spec.GetString("next");
                animation.Shades = shades;
                animation.From = spec.GetString("from") ?? shades;
                object transition = spec.Get("transition");
                animation.IsTransition = transition is bool && (bool)transition;
                object isInternal = spec.Get("internal");
                animation.IsInternal = isInternal is bool && (bool)isInternal;
                set.Animations[name] = animation;
            }
            if (!set.Animations.ContainsKey("idle")) throw new InvalidDataException("manifest.json has no idle");

            string iconPath = Path.Combine(dir, "menubar.png");
            if (File.Exists(iconPath))
            {
                try
                {
                    using (Bitmap icon = ReadBitmap(iconPath))
                    {
                        set.MenuIconSize = Math.Min(icon.Width, icon.Height);
                        set.MenuIcon = LoadPixels(iconPath, set.MenuIconSize, set.MenuIconSize);
                    }
                }
                catch (Exception) { }
            }
            return set;
        }

        /// The gesture that moves the shades between two positions, if there is one.
        public string Transition(string from, string to)
        {
            foreach (KeyValuePair<string, Animation> pair in Animations)
            {
                if (pair.Value.IsTransition && pair.Value.From == from && pair.Value.Shades == to) return pair.Key;
            }
            return null;
        }

        /// Read into memory first: Bitmap(path) would keep the file locked, and
        /// the installer swaps the frames folder while he runs.
        private static Bitmap ReadBitmap(string path)
        {
            using (MemoryStream stream = new MemoryStream(File.ReadAllBytes(path)))
            using (Image image = Image.FromStream(stream))
            {
                return new Bitmap(image);
            }
        }

        public static int[] LoadPixels(string path, int width, int height)
        {
            using (Bitmap source = ReadBitmap(path))
            using (Bitmap canvas = new Bitmap(width, height, PixelFormat.Format32bppArgb))
            {
                if (source.Width == width && source.Height == height)
                    return Pixels.FromBitmap(source);
                using (Graphics g = Graphics.FromImage(canvas))
                {
                    g.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.NearestNeighbor;
                    g.PixelOffsetMode = System.Drawing.Drawing2D.PixelOffsetMode.Half;
                    g.DrawImage(source, new Rectangle(0, 0, width, height));
                }
                return Pixels.FromBitmap(canvas);
            }
        }
    }

    /// Straight-alpha ARGB pixel buffers, and moving them in and out of GDI+.
    internal static class Pixels
    {
        public static int[] FromBitmap(Bitmap bitmap)
        {
            Rectangle rect = new Rectangle(0, 0, bitmap.Width, bitmap.Height);
            BitmapData data = bitmap.LockBits(rect, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            try
            {
                int[] pixels = new int[bitmap.Width * bitmap.Height];
                for (int y = 0; y < bitmap.Height; y++)
                    Marshal.Copy(new IntPtr(data.Scan0.ToInt64() + (long)y * data.Stride), pixels, y * bitmap.Width, bitmap.Width);
                return pixels;
            }
            finally
            {
                bitmap.UnlockBits(data);
            }
        }

        public static Bitmap ToBitmap(int[] pixels, int width, int height)
        {
            Bitmap bitmap = new Bitmap(width, height, PixelFormat.Format32bppArgb);
            BitmapData data = bitmap.LockBits(new Rectangle(0, 0, width, height), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
            try
            {
                for (int y = 0; y < height; y++)
                    Marshal.Copy(pixels, y * width, new IntPtr(data.Scan0.ToInt64() + (long)y * data.Stride), width);
            }
            finally
            {
                bitmap.UnlockBits(data);
            }
            return bitmap;
        }

        public static void SavePng(int[] pixels, int width, int height, string path)
        {
            using (Bitmap bitmap = ToBitmap(pixels, width, height)) bitmap.Save(path, ImageFormat.Png);
        }

        /// Source-over, both straight alpha.
        public static void Composite(int[] dest, int destWidth, int destHeight, int[] src, int srcWidth, int srcHeight, int left, int top)
        {
            for (int y = 0; y < srcHeight; y++)
            {
                int dy = top + y;
                if (dy < 0 || dy >= destHeight) continue;
                for (int x = 0; x < srcWidth; x++)
                {
                    int dx = left + x;
                    if (dx < 0 || dx >= destWidth) continue;
                    int s = src[y * srcWidth + x];
                    int sa = (s >> 24) & 0xFF;
                    if (sa == 0) continue;
                    int i = dy * destWidth + dx;
                    if (sa == 255) { dest[i] = s; continue; }
                    int d = dest[i];
                    int da = (d >> 24) & 0xFF;
                    int oa = sa + da * (255 - sa) / 255;
                    if (oa == 0) { dest[i] = 0; continue; }
                    int r = (((s >> 16) & 0xFF) * sa + ((d >> 16) & 0xFF) * da * (255 - sa) / 255) / oa;
                    int g = (((s >> 8) & 0xFF) * sa + ((d >> 8) & 0xFF) * da * (255 - sa) / 255) / oa;
                    int b = ((s & 0xFF) * sa + (d & 0xFF) * da * (255 - sa) / 255) / oa;
                    dest[i] = (oa << 24) | (r << 16) | (g << 8) | b;
                }
            }
        }
    }

    /// Draws Rick at a whole number of screen pixels per sprite pixel.
    /// Helpers (subagents) stand beside him in a window of their own now
    /// (Companions.cs), as on the Mac, so his canvas is just him.
    internal static class Painter
    {
        /// Sprite columns kept clear on his left. None since the helpers moved
        /// out; kept so callers that add it still line up.
        public const int StripColumns = 0;
        public static readonly int ClaudeOrange = unchecked((int)0xFFE87A52);
        /// The Mac's Palette.working, for the "+3" beside the helpers.
        public static readonly int Working = unchecked((int)0xFFD97857);
        public static readonly int Ink = unchecked((int)0xFF17120F);

        /// `helpers` is no longer drawn here; see HelpersArt.
        public static int[] Render(SpriteSet sprites, int[] frame, int pixel, int helpers, out int width, out int height)
        {
            return Render(sprites, frame, pixel, false, null, out width, out height);
        }

        /// Into `reuse` when it's the right size. `mirrored`: facing left (the
        /// profile frames are drawn facing right).
        public static int[] Render(SpriteSet sprites, int[] frame, int pixel, bool mirrored, int[] reuse,
            out int width, out int height)
        {
            return Render(frame, sprites.Width, sprites.Height, pixel, mirrored, reuse, out width, out height);
        }

        public static int[] Render(int[] frame, int columns, int rows, int pixel, bool mirrored, int[] reuse,
            out int width, out int height)
        {
            width = (columns + StripColumns) * pixel;
            height = rows * pixel;
            int[] output = reuse != null && reuse.Length == width * height ? reuse : new int[width * height];
            Array.Clear(output, 0, output.Length);
            for (int y = 0; y < rows; y++)
            {
                for (int x = 0; x < columns; x++)
                {
                    int color = frame[y * columns + (mirrored ? columns - 1 - x : x)];
                    if (((color >> 24) & 0xFF) == 0) continue;
                    Fill(output, width, (x + StripColumns) * pixel, y * pixel, pixel, pixel, color);
                }
            }
            return output;
        }

        public static void Fill(int[] buffer, int bufferWidth, int left, int top, int w, int h, int color)
        {
            int bufferHeight = buffer.Length / bufferWidth;
            for (int y = Math.Max(0, top); y < Math.Min(bufferHeight, top + h); y++)
            {
                int row = y * bufferWidth;
                for (int x = Math.Max(0, left); x < Math.Min(bufferWidth, left + w); x++) buffer[row + x] = color;
            }
        }

        /// One sprite pixel in screen pixels: the chosen size in DIPs times the
        /// monitor's scale, rounded to a whole number so every sprite pixel is
        /// the same width (a fractional size makes straight edges wobble).
        public static int PixelSize(double scale, int dpi)
        {
            return Math.Max(1, (int)Math.Round(scale * dpi / 96.0, MidpointRounding.AwayFromZero));
        }
    }
}
