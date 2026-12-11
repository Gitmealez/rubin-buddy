// rick.exe --render-panel <dir>
//
// The 2.0 windows drawn to PNGs with made-up sessions, exactly as they draw
// on screen (same views, same code): the companion panel light and dark, with
// sessions and empty, at 200% like the Mac's renders and at 100% and 150%;
// the welcome card; Saved thoughts; a thought picture; and the GIF, with its
// frames read back out of the file to prove it decodes.

using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Text;

namespace Rick
{
    internal static class PanelRender
    {
        public static int Run(string directory)
        {
            try
            {
                Native.MakeDpiAware();
                Directory.CreateDirectory(directory);
                SpriteSet sprites = SpriteSet.Load(Paths.FramesDir);
                int written = 0;
                StringBuilder report = new StringBuilder();

                foreach (bool dark in new[] { false, true })
                {
                    string suffix = dark ? "dark" : "light";
                    Theme theme = dark ? Theme.DarkTheme : Theme.Light;
                    written += Save(Panel(sprites, theme, 2.0, true, dark), directory, "panel-" + suffix + ".png");
                    written += Save(Panel(sprites, theme, 2.0, false, dark), directory, "panel-empty-" + suffix + ".png");
                    written += Save(Welcome(sprites, theme, 2.0, !dark), directory, "welcome-" + suffix + ".png");
                    written += Save(Thoughts(theme, 2.0), directory, "thoughts-" + suffix + ".png");
                }
                written += Save(Panel(sprites, Theme.Light, 1.0, true, false), directory, "panel-light-100.png");
                written += Save(WithSection(sprites, Theme.Light, 2.0), directory, "panel-section-light.png");
                written += Save(Panel(sprites, Theme.DarkTheme, 1.5, true, true), directory, "panel-dark-150.png");
                written += Save(ThoughtsEmpty(Theme.Light, 1.0), directory, "thoughts-empty-light-100.png");

                using (Bitmap picture = ThoughtPicture.Render("Remove one more thing.", sprites, Idle(sprites)))
                    written += Save(new Bitmap(picture), directory, "thought-picture.png");
                using (Bitmap picture = ThoughtPicture.Render(
                    "The work tells you when it’s finished. Your job is to keep listening long enough to hear it say so.",
                    sprites, Idle(sprites)))
                    written += Save(new Bitmap(picture), directory, "thought-picture-long.png");

                // The GIF, then its frames as a decoder sees them.
                string gif = Path.Combine(directory, "rick.gif");
                RickGif.Write(gif, sprites, null);
                written++;
                int width, height;
                List<GifFrame> frames = RickGif.Frames(sprites, null, out width, out height);
                int totalTicks = 0;
                foreach (GifFrame f in frames) totalTicks += f.Hold;
                using (Image image = Image.FromFile(gif))
                {
                    FrameDimension time = new FrameDimension(image.FrameDimensionsList[0]);
                    int count = image.GetFrameCount(time);
                    byte[] delays = image.GetPropertyItem(0x5100).Value;
                    int total = 0;
                    StringBuilder list = new StringBuilder();
                    for (int i = 0; i < count; i++)
                    {
                        int delay = BitConverter.ToInt32(delays, i * 4);
                        total += delay;
                        list.Append(delay).Append(i + 1 < count ? "," : "");
                    }
                    report.AppendLine("gif " + width + "x" + height + ", " + count + " frames (expected " + frames.Count
                        + "), " + total + " cs in all (expected " + Math.Round(totalTicks * 100.0 / 30) + "), "
                        + new FileInfo(gif).Length + " bytes");
                    report.AppendLine("delays (cs): " + list);
                    for (int i = 0; i < Math.Min(count, 40); i += (i < 8 ? 1 : 4))
                    {
                        image.SelectActiveFrame(time, i);
                        // On a checkerboard, so transparency shows.
                        using (Bitmap check = new Bitmap(image.Width, image.Height))
                        {
                            using (Graphics g = Graphics.FromImage(check))
                            {
                                for (int y = 0; y < check.Height; y += 12)
                                    for (int x = 0; x < check.Width; x += 12)
                                        using (SolidBrush b = new SolidBrush(((x + y) / 12) % 2 == 0 ? Color.FromArgb(200, 200, 200) : Color.FromArgb(150, 150, 150)))
                                            g.FillRectangle(b, x, y, 12, 12);
                                g.DrawImageUnscaled(image, 0, 0);
                            }
                            written += Save(new Bitmap(check), directory, "gif-frame-" + i.ToString("00") + ".png");
                        }
                    }
                }
                File.WriteAllText(Path.Combine(directory, "render.txt"), report.ToString());
                Cli.WriteLine("Wrote " + written + " files to " + Path.GetFullPath(directory));
                Cli.WriteLine(report.ToString().TrimEnd());
                return 0;
            }
            catch (Exception e)
            {
                Cli.WriteLine("render failed: " + e);
                return 1;
            }
        }

        private static int Save(Bitmap bitmap, string directory, string name)
        {
            using (bitmap) bitmap.Save(Path.Combine(directory, name), ImageFormat.Png);
            return 1;
        }

        private static int[] Idle(SpriteSet sprites)
        {
            return sprites.Animations["idle"].Frames[0].Pixels;
        }

        private static int[] First(SpriteSet sprites, string name)
        {
            Animation animation;
            return sprites.Animations.TryGetValue(name, out animation) ? animation.Frames[0].Pixels : Idle(sprites);
        }

        private static Session Fake(string id, string project, string phase, string detail, string provider, int helpers,
            string host, double now, params object[] marks)
        {
            Session s = new Session();
            s.Id = id;
            s.Project = project;
            s.Phase = phase;
            s.Detail = detail;
            s.Updated = now - 30;
            s.Event = phase == "working" ? "PreToolUse" : "Stop";
            s.Provider = provider;
            s.Helpers = helpers;
            s.Host = host;
            for (int i = 0; i + 1 < marks.Length; i += 2)
                s.Timeline.Add(new Session.Mark(now - Convert.ToDouble(marks[i]), (string)marks[i + 1]));
            return s;
        }

        /// The panel with made-up sessions (or none), rounded like the window.
        private static Bitmap Panel(SpriteSet sprites, Theme theme, double scale, bool withSessions, bool focusing)
        {
            double now = Buddy.UnixNow();
            PanelView view = new PanelView();
            view.Sprites = sprites;
            view.Theme = theme;
            view.Scale = scale;
            PanelModel m = new PanelModel();
            m.Version = "2.0";
            m.Now = now;
            if (withSessions)
            {
                m.Sessions.Add(Fake("a", "acme-web", "waiting", "Permission requested", "claude", 2, "WindowsTerminal.exe", now,
                    3300, "working", 2400, "ready", 1500, "working", 140, "waiting"));
                m.Sessions.Add(Fake("b", "notes", "working", "Working", "codex", 0, null, now,
                    2000, "working", 1200, "waiting", 1100, "working"));
                m.Sessions.Add(Fake("c", "rick", "ready", "Ready for your review", "claude", 0, "Code.exe", now,
                    900, "working", 240, "ready"));
                m.HostNames["WindowsTerminal.exe"] = "Windows Terminal";
                m.HostNames["Code.exe"] = "Visual Studio Code";
                m.Status = "Claude needs you in acme-web";
                m.StatusPhase = "waiting";
                m.Pose = First(sprites, "look");
                m.Thought = "Remove one more thing.";
                m.Focusing = focusing;
                m.FocusMinutesLeft = 18;
                m.CanClearReady = true;
            }
            else
            {
                m.Pose = Idle(sprites);
                m.EmptyHint = "Works on his own. Connect Claude Code or Codex in Settings.";
                m.Thought = "Begin badly. Begin anyway.";
                m.ThoughtKept = focusing;
                m.Quiet = focusing;
                m.Notice = focusing ? "Saved on this PC." : "";
            }
            view.Model = m;
            return Rounded(view.Render(view.PixelWidth), theme, (int)Math.Round(8 * scale));
        }

        /// Where a section and a footer link of someone else's would go.
        private sealed class Placeholder : PanelSection
        {
            public override int Height(int width, double scale, Theme theme) { return (int)Math.Round(64 * scale); }

            public override void Paint(Graphics g, Rectangle bounds, Theme theme, double scale)
            {
                using (Pen pen = new Pen(theme.Tertiary, (float)Math.Max(1, scale)))
                {
                    pen.DashStyle = System.Drawing.Drawing2D.DashStyle.Dash;
                    g.DrawRectangle(pen, bounds.X, bounds.Y, bounds.Width - 1, bounds.Height - 1);
                }
                Font font = Fonts.Ui(12, false, scale);
                string text = "A section goes here (PanelSection)";
                Size size = Draw.Measure(text, font);
                Draw.Text(g, text, font, theme.Secondary, new Rectangle(bounds.X + (bounds.Width - size.Width) / 2,
                    bounds.Y + (bounds.Height - size.Height) / 2, size.Width + 1, size.Height), Draw.Line);
            }
        }

        private static Bitmap WithSection(SpriteSet sprites, Theme theme, double scale)
        {
            PanelView view = new PanelView();
            view.Sprites = sprites;
            view.Theme = theme;
            view.Scale = scale;
            PanelModel m = new PanelModel();
            m.Version = "2.0";
            m.Now = Buddy.UnixNow();
            m.Pose = Idle(sprites);
            m.Status = "Claude is working in notes";
            m.StatusPhase = "working";
            m.Sessions.Add(Fake("b", "notes", "working", "Working", "claude", 1, null, m.Now, 1300, "working"));
            m.Thought = "Begin badly. Begin anyway.";
            Placeholder section = new Placeholder();
            section.Id = "demo";
            m.Sections.Add(section);
            m.Links.Add(new[] { "room", "Room" });
            view.Model = m;
            return Rounded(view.Render(view.PixelWidth), theme, (int)Math.Round(8 * scale));
        }

        private static Bitmap Welcome(SpriteSet sprites, Theme theme, double scale, bool returning)
        {
            WelcomeView view = new WelcomeView();
            view.Sprites = sprites;
            view.Theme = theme;
            view.Scale = scale;
            view.Icon = First(sprites, "wave");
            view.Returning = returning;
            view.Choices.Add(new WelcomeChoice("claude", "Follow Claude Code", "Status, helpers and knocks. Never your prompts or code."));
            view.Choices.Add(new WelcomeChoice("codex", "Follow Codex", "Then trust his hooks in Codex /hooks."));
            view.Choices.Add(new WelcomeChoice("perch", "Stand on your window", ""));
            view.Choices.Add(new WelcomeChoice("groove", "Headphones when music plays", ""));
            view.Choices.Add(new WelcomeChoice("login", "Start with Windows", ""));
            view.IsOn = delegate(string id) { return id != "codex"; };
            return view.Render(view.PixelWidth);
        }

        private static Bitmap Thoughts(Theme theme, double scale)
        {
            ThoughtsView view = new ThoughtsView();
            view.Theme = theme;
            view.Scale = scale;
            view.Thoughts.Add("Remove one more thing.");
            view.Thoughts.Add("Begin badly. Begin anyway.");
            view.Thoughts.Add("The work tells you when it’s finished. Your job is to keep listening long enough to hear it say so.");
            view.Done = "copy:1";
            return view.Render((int)Math.Round(440 * scale));
        }

        private static Bitmap ThoughtsEmpty(Theme theme, double scale)
        {
            ThoughtsView view = new ThoughtsView();
            view.Theme = theme;
            view.Scale = scale;
            return view.Render((int)Math.Round(440 * scale));
        }

        /// Windows 11 rounds the panel's corners; show that in the render.
        private static Bitmap Rounded(Bitmap opaque, Theme theme, int radius)
        {
            Bitmap result = new Bitmap(opaque.Width, opaque.Height, PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(result))
            using (TextureBrush brush = new TextureBrush(opaque))
            using (System.Drawing.Drawing2D.GraphicsPath path = Draw.Rounded(new RectangleF(0, 0, opaque.Width, opaque.Height), radius))
            {
                g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
                g.FillPath(brush, path);
            }
            opaque.Dispose();
            return result;
        }
    }
}
