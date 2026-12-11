// rick.exe --snapshot <dir>
//
// Renders him exactly as the live windows would (same painter, same DPI
// arithmetic, same bubble layout) to PNGs, so his look can be checked without
// a screen: a few animations frame by frame, a bubble, two little desktop
// scenes, the tray icon, and in desk\ the desktop side: jumps, throws,
// strolls, headphones, the glow, his helpers, the candle, and him standing on
// a window.

using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Text;
using System.Windows.Forms;

namespace Rick
{
    internal static class Snapshot
    {
        public static int Run(string directory)
        {
            try
            {
                Native.MakeDpiAware();
                Directory.CreateDirectory(directory);
                SpriteSet sprites = SpriteSet.Load(Paths.FramesDir);
                Prefs prefs = new Prefs(true);
                double scale = Scale(prefs);
                Rectangle area = Screen.PrimaryScreen.WorkingArea;
                int dpi = Native.DpiAt(area.Right - 8, area.Bottom - 8);
                int pixel = Painter.PixelSize(scale, dpi);
                string choice = prefs.GetString("outfit", "seasonal");
                string outfit = choice == "seasonal" ? Buddy.SeasonalOutfit(Buddy.Today()) : choice == "none" ? null : choice;
                int written = 0;

                foreach (string name in new[] { "idle", "think", "stroke", "glasses", "look", "nod" })
                {
                    Animation animation;
                    if (!sprites.Animations.TryGetValue(name, out animation)) continue;
                    for (int i = 0; i < animation.Frames.Count; i++)
                    {
                        int w, h;
                        int[] canvas = Painter.Render(sprites, animation.Frames[i].Wearing(outfit), pixel, 0, out w, out h);
                        Pixels.SavePng(canvas, w, h, Path.Combine(directory, name + "-" + i + ".png"));
                        written++;
                    }
                }

                Frame idle = sprites.Animations["idle"].Frames[0];
                int iw, ih;
                int[] plain = Painter.Render(sprites, idle.Pixels, pixel, 0, out iw, out ih);
                Pixels.SavePng(plain, iw, ih, Path.Combine(directory, "idle-0-plain.png"));
                written++;
                written += DeskShots.Write(directory, sprites, pixel, dpi / 96.0, outfit);

                double dpiScale = dpi / 96.0;
                string line = "Half of this is scaffolding.";
                BubbleLayout layout = Bubble.Measure(line, dpiScale, pixel);
                BubblePlacement alone = new BubblePlacement();
                alone.TailDown = true;
                alone.TailX = layout.Width / 2;
                int bw, bh;
                int[] bubble = Bubble.Render(layout, alone, out bw, out bh);
                Pixels.SavePng(bubble, bw, bh, Path.Combine(directory, "bubble.png"));
                written++;

                written += Scene(directory, "scene.png", sprites, sprites.Animations["nod"].Frames[2].Wearing(outfit),
                    outfit, pixel, dpiScale, line, false);
                written += Scene(directory, "scene-top.png", sprites, sprites.Animations["look"].Frames[0].Wearing(outfit),
                    outfit, pixel, dpiScale,
                    "Claude\u2019s asking you something in rubin-buddy. Take a look when you\u2019re ready.", true);

                int traySize = Math.Max(16, SystemInformation.SmallIconSize.Width);
                foreach (bool light in new[] { false, true })
                {
                    using (Bitmap icon = Buddy.TrayBitmap(sprites, traySize, light))
                    {
                        int[] pixels = Pixels.FromBitmap(icon);
                        // Shown on its taskbar colour, four times larger, for looking at.
                        int zoom = 4, size = traySize * zoom;
                        int[] view = new int[size * size];
                        Painter.Fill(view, size, 0, 0, size, size, light ? unchecked((int)0xFFEEEEEE) : unchecked((int)0xFF1C1C1C));
                        int[] big = new int[size * size];
                        for (int y = 0; y < size; y++)
                            for (int x = 0; x < size; x++)
                                big[y * size + x] = pixels[(y / zoom) * traySize + x / zoom];
                        Pixels.Composite(view, size, size, big, size, size, 0, 0);
                        Pixels.SavePng(view, size, size, Path.Combine(directory, light ? "tray-light.png" : "tray-dark.png"));
                        written++;
                    }
                }

                File.WriteAllText(Path.Combine(directory, "snapshot.txt"),
                    "version " + Paths.Version + "\r\ndpi " + dpi + "\r\nsprite pixel " + pixel + " px (size " + scale
                    + " DIPs)\r\noutfit " + (outfit ?? "none") + "\r\ntray icon " + traySize + " px\r\nframes "
                    + Paths.FramesDir + "\r\n");
                Cli.WriteLine("Wrote " + written + " PNGs to " + Path.GetFullPath(directory));
                return 0;
            }
            catch (Exception e)
            {
                Cli.WriteLine("snapshot failed: " + e);
                return 1;
            }
        }

        private static double Scale(Prefs prefs)
        {
            double scale;
            string fromEnv = Environment.GetEnvironmentVariable("RUBIN_SCALE");
            if (!string.IsNullOrEmpty(fromEnv) && double.TryParse(fromEnv, System.Globalization.NumberStyles.Float,
                    System.Globalization.CultureInfo.InvariantCulture, out scale) && scale >= 1)
                return scale;
            switch (prefs.GetString("size", "Small"))
            {
                case "Medium": return 3.5;
                case "Large": return 5.0;
            }
            return 2.5;
        }

        /// A small desktop with a taskbar: Rick where he'd stand, the bubble
        /// where the live code would put it.
        private static int Scene(string directory, string file, SpriteSet sprites, int[] frame, string outfit,
            int pixel, double dpiScale, string text, bool nearTop)
        {
            int sceneW = (int)(560 * dpiScale), sceneH = (int)(380 * dpiScale);
            int taskbar = (int)(48 * dpiScale);
            Rectangle area = new Rectangle(0, 0, sceneW, sceneH - taskbar);
            int[] scene = new int[sceneW * sceneH];
            for (int y = 0; y < sceneH; y++)
            {
                // a quiet wallpaper gradient, so soft edges show against something
                int r = 58 + y * 40 / sceneH, g = 96 + y * 50 / sceneH, b = 140 + y * 40 / sceneH;
                int color = unchecked((int)0xFF000000) | (r << 16) | (g << 8) | b;
                for (int x = 0; x < sceneW; x++) scene[y * sceneW + x] = color;
            }
            Painter.Fill(scene, sceneW, 0, sceneH - taskbar, sceneW, taskbar, unchecked((int)0xFF202020));

            int w, h;
            int[] rick = Painter.Render(sprites, frame, pixel, nearTop ? 2 : 0, out w, out h);
            int margin = (int)Math.Round(24 * dpiScale);
            int left = area.Right - w - margin;
            int bottom = nearTop ? h + (int)(10 * dpiScale) : area.Bottom - margin;
            int top = bottom - h;
            Pixels.Composite(scene, sceneW, sceneH, rick, w, h, left, top);

            int speakTop = top + (outfit == null ? Math.Max(0, sprites.Headroom - 1) * pixel : 0);
            Rectangle speaker = new Rectangle(left + Painter.StripColumns * pixel, speakTop, sprites.Width * pixel, bottom - speakTop);
            BubbleLayout layout = Bubble.Measure(text, dpiScale, pixel);
            BubblePlacement placement = Bubble.Place(layout, speaker, area);
            int bw, bh;
            int[] bubble = Bubble.Render(layout, placement, out bw, out bh);
            Pixels.Composite(scene, sceneW, sceneH, bubble, bw, bh, placement.X, placement.Y);
            Pixels.SavePng(scene, sceneW, sceneH, Path.Combine(directory, file));
            return 1;
        }
    }

    /// The desktop side (App.Desk.cs), drawn the way the live windows draw
    /// it: the jump, throw, stroll and headphones frames, the glow, his
    /// helpers, the candle, and him standing on a window and inside a
    /// maximized one. Into <dir>\desk.
    internal static class DeskShots
    {
        private static readonly string[] Poses =
        {
            "charge", "flip", "land", "leap", "touchdown", "puff", "walk", "grabbed", "held", "phones", "groove",
            "unphones", "feel", "fingerup", "sway", "charge-phones", "flip-phones", "land-phones", "knock", "proud",
            "sitdown", "meditate", "sleep", "standup", "stretch", "candle", "helper",
        };

        public static int Write(string root, SpriteSet sprites, int pixel, double scale, string outfit)
        {
            string directory = Path.Combine(root, "desk");
            Directory.CreateDirectory(directory);
            int written = 0, w, h;
            foreach (string name in Poses)
            {
                Animation animation;
                if (!sprites.Animations.TryGetValue(name, out animation)) continue;
                for (int i = 0; i < animation.Frames.Count; i++)
                {
                    int[] art = Painter.Render(sprites, animation.Frames[i].Wearing(outfit), pixel, false, null, out w, out h);
                    Pixels.SavePng(OnBackdrop(art, w, h), w, h, Path.Combine(directory, name + "-" + i + ".png"));
                    written++;
                }
            }
            // Walking left: the profile frames mirrored.
            Animation walk;
            if (sprites.Animations.TryGetValue("walk", out walk))
            {
                int[] art = Painter.Render(sprites, walk.Frames[0].Wearing(outfit), pixel, true, null, out w, out h);
                Pixels.SavePng(OnBackdrop(art, w, h), w, h, Path.Combine(directory, "walk-0-left.png"));
                written++;
            }

            // The glow, through its breath, on the working pose.
            GlowPainter glow = new GlowPainter();
            int[] stroke = sprites.Animations["stroke"].Frames[0].Wearing(outfit);
            foreach (double level in new[] { 0.2, 0.42, 0.64 })
            {
                int[] art = Painter.Render(sprites, stroke, pixel, false, null, out w, out h);
                glow.Apply(art, w, h, stroke, pixel, false, level);
                Pixels.SavePng(OnBackdrop(art, w, h), w, h,
                    Path.Combine(directory, "glow-" + (int)(level * 100) + ".png"));
                written++;
            }

            // Helpers beside him: one, three, four, and seven ("+3").
            HelpersArt helpers = new HelpersArt(sprites);
            int[] idle = sprites.Animations["idle"].Frames[0].Wearing(outfit);
            foreach (int count in new[] { 1, 3, 4, 7 })
            {
                helpers.SetCount(count);
                int hw, hh;
                int[] crowd = helpers.Render(pixel, scale, true, null, out hw, out hh);
                int[] him = Painter.Render(sprites, idle, pixel, false, null, out w, out h);
                int sceneW = hw + w, sceneH = h;
                int[] scene = Backdrop(sceneW, sceneH);
                Pixels.Composite(scene, sceneW, sceneH, crowd, hw, hh, 0, 0);
                Pixels.Composite(scene, sceneW, sceneH, him, w, h, hw - 2 * pixel, 0);
                Pixels.SavePng(scene, sceneW, sceneH, Path.Combine(directory, "helpers-" + count + ".png"));
                written++;
            }

            // Sitting with you: the candle just to his right.
            Animation candle;
            if (sprites.Animations.TryGetValue("candle", out candle))
            {
                int[] him = Painter.Render(sprites, sprites.Animations["meditate"].Frames[0].Wearing(outfit), pixel,
                    false, null, out w, out h);
                int cw, ch;
                int[] flame = Painter.Render(sprites, candle.Frames[0].Pixels, pixel, false, null, out cw, out ch);
                int sceneW = w + 14 * pixel, sceneH = h;
                int[] scene = Backdrop(sceneW, sceneH);
                Pixels.Composite(scene, sceneW, sceneH, flame, cw, ch, 14 * pixel, 0);
                Pixels.Composite(scene, sceneW, sceneH, him, w, h, 0, 0);
                Pixels.SavePng(scene, sceneW, sceneH, Path.Combine(directory, "sit-candle.png"));
                written++;
            }

            written += WindowScene(directory, "perch-top.png", sprites, pixel, scale, outfit, false);
            written += WindowScene(directory, "perch-maximized.png", sprites, pixel, scale, outfit, true);
            return written;
        }

        /// A desktop with one window: him on its top edge (glowing, two
        /// helpers beside him), or inside it when it's maximized.
        private static int WindowScene(string directory, string file, SpriteSet sprites, int pixel, double scale,
            string outfit, bool maximized)
        {
            int sceneW = (int)(720 * scale), sceneH = (int)(460 * scale), taskbar = (int)(48 * scale);
            Rectangle area = new Rectangle(0, 0, sceneW, sceneH - taskbar);
            Rectangle frame = maximized ? area
                : new Rectangle((int)(90 * scale), (int)(150 * scale), (int)(460 * scale), (int)(250 * scale));
            int[] scene = Backdrop(sceneW, sceneH);
            Painter.Fill(scene, sceneW, 0, sceneH - taskbar, sceneW, taskbar, unchecked((int)0xFF202020));
            Painter.Fill(scene, sceneW, frame.X, frame.Y, frame.Width, frame.Height, unchecked((int)0xFFFAFAFA));
            Painter.Fill(scene, sceneW, frame.X, frame.Y, frame.Width, (int)(32 * scale), unchecked((int)0xFFE6E6E6));
            Painter.Fill(scene, sceneW, frame.X, frame.Y + (int)(32 * scale), frame.Width, (int)(48 * scale),
                unchecked((int)0xFFF1F1F1));

            int w, h;
            int[] stroke = sprites.Animations["stroke"].Frames[0].Wearing(outfit);
            int[] him = Painter.Render(sprites, stroke, pixel, false, null, out w, out h);
            new GlowPainter().Apply(him, w, h, stroke, pixel, false, 0.55);
            int left, bottom;
            PerchMath.Origin(frame, area, true, w, h, sprites.Baseline * pixel, scale, 0.85, null, out left, out bottom);
            HelpersArt helpers = new HelpersArt(sprites);
            helpers.SetCount(2);
            int hw, hh;
            int[] crowd = helpers.Render(pixel, scale, true, null, out hw, out hh);
            Pixels.Composite(scene, sceneW, sceneH, crowd, hw, hh, left + 2 * pixel - hw, bottom - hh);
            Pixels.Composite(scene, sceneW, sceneH, him, w, h, left, bottom - h);
            Pixels.SavePng(scene, sceneW, sceneH, Path.Combine(directory, file));
            return 1;
        }

        private static int[] Backdrop(int w, int h)
        {
            int[] scene = new int[w * h];
            for (int y = 0; y < h; y++)
            {
                int r = 58 + y * 40 / h, g = 96 + y * 50 / h, b = 140 + y * 40 / h;
                int color = unchecked((int)0xFF000000) | (r << 16) | (g << 8) | b;
                for (int x = 0; x < w; x++) scene[y * w + x] = color;
            }
            return scene;
        }

        private static int[] OnBackdrop(int[] art, int w, int h)
        {
            int[] scene = Backdrop(w, h);
            Pixels.Composite(scene, w, h, art, w, h, 0, 0);
            return scene;
        }
    }
}
