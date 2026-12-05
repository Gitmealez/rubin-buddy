// rick.exe --snapshot <dir>
//
// Renders him exactly as the live windows would (same painter, same DPI
// arithmetic, same bubble layout) to PNGs, so his look can be checked without
// a screen: a few animations frame by frame, a bubble, the helper dots, two
// little desktop scenes, and the tray icon.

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
                int[] busy = Painter.Render(sprites, idle.Wearing(outfit), pixel, 3, out iw, out ih);
                Pixels.SavePng(busy, iw, ih, Path.Combine(directory, "idle-0-helpers.png"));
                written += 2;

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
}
