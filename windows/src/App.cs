// The running Rick: his window, the animation engine (same 30 Hz tick, frame
// holds and shade transitions as the Mac), speech, the tray icon and menu,
// and following Claude Code / Codex sessions.

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

namespace Rick
{
    internal static class App
    {
        public static int Run()
        {
            Native.MakeDpiAware();
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
            Application.ThreadException += delegate(object sender, ThreadExceptionEventArgs e)
            {
                Log.Write("error: " + e.Exception);
            };
            AppDomain.CurrentDomain.UnhandledException += delegate(object sender, UnhandledExceptionEventArgs e)
            {
                Log.Write("fatal: " + e.ExceptionObject);
            };

            // Two of him is confusing, and both would fight over the same spot.
            bool created;
            using (Mutex single = new Mutex(true, "Local\\RubinBuddy-Rick-" + Paths.Tag(Paths.StateBase), out created))
            {
                if (!created) return 0;
                SpriteSet sprites;
                try
                {
                    sprites = SpriteSet.Load(Paths.FramesDir);
                }
                catch (Exception e)
                {
                    Log.Write("could not load frames from " + Paths.FramesDir + ": " + e.Message);
                    MessageBox.Show("Rick couldn't load his frames from " + Paths.FramesDir + ".\n\n" + e.Message
                        + "\n\nRun the installer again to repair him.", "Rick", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                    return 1;
                }
                Buddy buddy = new Buddy(sprites);
                buddy.Start();
                Application.Run();
                GC.KeepAlive(single);
            }
            return 0;
        }
    }

    /// One agent session, as rick.exe --hook (or session-event.py) recorded it.
    internal sealed class Session
    {
        public string Id;
        public string Project;
        public string Phase;
        public string Detail;
        public string Event;
        public string Provider;
        public double Updated;
        public double FailedAt;
        public double RecoveredAt;
        public int Helpers;
        /// When the phase changed, oldest first (2.0).
        public List<Mark> Timeline = new List<Mark>();
        /// The exe the session runs in, e.g. WindowsTerminal.exe, for "Take me
        /// there" (2.0). A file name only, never a path or a title.
        public string Host;

        /// "Clear ready": ready sessions you've already looked at, by ID, with
        /// the update you saw. A newer update shows them again.
        public static readonly Dictionary<string, double> Acknowledged = new Dictionary<string, double>();

        public string AgentName { get { return Provider == "codex" ? "Codex" : "Claude"; } }
        public int HelperCount { get { return Math.Max(0, Math.Min(Helpers, 20)); } }

        /// When the current phase began: its timeline mark, else the last update.
        public double PhaseSince
        {
            get
            {
                if (Timeline.Count > 0 && Timeline[Timeline.Count - 1].Phase == Phase) return Timeline[Timeline.Count - 1].Time;
                return Updated;
            }
        }

        /// The last `window` seconds as runs of one phase each, oldest first,
        /// for the panel's timeline. Time before the first mark is left out
        /// rather than guessed; stale work past 30 minutes turns "unknown".
        public List<Run> Segments(double now, double window)
        {
            double start = now - window;
            List<Mark> marks = new List<Mark>(Timeline);
            if (marks.Count == 0 || marks[marks.Count - 1].Phase != Phase) marks.Add(new Mark(PhaseSince, Phase));
            List<Run> runs = new List<Run>();
            for (int i = 0; i < marks.Count; i++)
            {
                Mark mark = marks[i];
                double end = i + 1 < marks.Count ? marks[i + 1].Time : now;
                double from = Math.Max(mark.Time, start);
                if (end <= from || mark.Phase == "ended") continue;
                if (mark.Phase == "working" && i + 1 == marks.Count && end - mark.Time > 1800)
                {
                    // The same rule as EffectivePhase: past half an hour of
                    // silence the work is "unknown", not still going.
                    double staleFrom = Math.Max(mark.Time + 1800, start);
                    if (staleFrom > from) runs.Add(new Run(from, staleFrom, "working"));
                    from = Math.Max(from, staleFrom);
                    runs.Add(new Run(from, end, "unknown"));
                    continue;
                }
                runs.Add(new Run(from, end, mark.Phase));
            }
            return runs;
        }

        /// "4m", "2h", "now": how long it's been in this phase.
        public static string ShortDuration(double seconds)
        {
            if (seconds < 60) return "now";
            if (seconds < 3600) return (int)(seconds / 60) + "m";
            if (seconds < 86400) return (int)(seconds / 3600) + "h";
            return (int)(seconds / 86400) + "d";
        }

        /// Silence is not evidence of completion: keep an unresolved wait, but
        /// call stale work unknown rather than done.
        public string EffectivePhase(double now)
        {
            if (Phase == "working" && now - Updated > 1800) return "unknown";
            return Phase;
        }

        public static int Priority(string phase)
        {
            switch (phase)
            {
                case "waiting": return 5;
                case "ready": return 4;
                case "working": return 3;
                case "unknown": return 2;
                case "idle": return 1;
            }
            return 0;
        }

        public static Session FromJson(JObject o)
        {
            if (o == null) return null;
            Session s = new Session();
            s.Id = o.GetString("id");
            s.Phase = o.GetString("phase");
            if (s.Id == null || s.Phase == null || !o.TryGetNumber("updated", out s.Updated)) return null;
            s.Project = o.GetString("project") ?? "Claude Code";
            s.Detail = o.GetString("detail") ?? "";
            s.Event = o.GetString("event") ?? "";
            s.Provider = o.GetString("provider");
            o.TryGetNumber("failedAt", out s.FailedAt);
            o.TryGetNumber("recoveredAt", out s.RecoveredAt);
            double helpers;
            if (o.TryGetNumber("helpers", out helpers)) s.Helpers = Math.Max(0, Math.Min(20, (int)helpers));
            List<object> timeline = o.Get("timeline") as List<object>;
            if (timeline != null)
            {
                foreach (object item in timeline)
                {
                    List<object> pair = item as List<object>;
                    if (pair == null || pair.Count != 2) continue;
                    JNumber time = pair[0] as JNumber;
                    string phase = pair[1] as string;
                    if (time != null && phase != null) s.Timeline.Add(new Mark(time.Value, phase));
                }
                if (s.Timeline.Count > 48) s.Timeline.RemoveRange(0, s.Timeline.Count - 48);
            }
            s.Host = ValidHost(o.GetString("host"));
            return s;
        }

        /// An exe file name and nothing else: no folders, nothing odd.
        public static string ValidHost(string host)
        {
            if (string.IsNullOrEmpty(host) || host.Length > 64) return null;
            if (!host.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) || host.Length < 5) return null;
            char first = host[0];
            if (!((first >= 'A' && first <= 'Z') || (first >= 'a' && first <= 'z') || (first >= '0' && first <= '9'))) return null;
            foreach (char c in host)
            {
                bool ok = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')
                    || c == '.' || c == '-' || c == '_' || c == ' ' || c == '(' || c == ')' || c == '+';
                if (!ok) return null;
            }
            return host;
        }

        /// AgentSession.ordered: waiting, ready, working, unknown, idle; newest
        /// first within each; ended and week-old sessions dropped, and ready
        /// ones you've cleared.
        public static List<Session> Ordered(IEnumerable<Session> all, double now)
        {
            List<Session> list = new List<Session>();
            foreach (Session s in all)
            {
                double seen;
                if (s.Phase == "ready" && Acknowledged.TryGetValue(s.Id, out seen) && seen >= s.Updated) continue;
                if (s.Phase != "ended" && now - s.Updated < 7 * 86400) list.Add(s);
            }
            list.Sort(delegate(Session a, Session b)
            {
                int pa = Priority(a.EffectivePhase(now)), pb = Priority(b.EffectivePhase(now));
                if (pa != pb) return pb.CompareTo(pa);
                return b.Updated.CompareTo(a.Updated);
            });
            return list;
        }

        /// One phase change: `[timestamp, phase]` in the file.
        public sealed class Mark
        {
            public readonly double Time;
            public readonly string Phase;
            public Mark(double time, string phase) { Time = time; Phase = phase; }
        }

        /// A stretch of one phase on the panel's timeline.
        public sealed class Run
        {
            public readonly double Start;
            public readonly double End;
            public readonly string Phase;
            public Run(double start, double end, string phase) { Start = start; End = end; Phase = phase; }
        }
    }

    internal sealed partial class Buddy
    {
        private const int TicksPerSecond = 30;
        private const string RunKey = "Software\\Microsoft\\Windows\\CurrentVersion\\Run";
        private const string RunValue = "Rick";

        private static readonly string[] SizeNames = { "Small", "Medium", "Large" };
        private static readonly double[] SizeScales = { 2.5, 3.5, 5.0 };
        private static readonly string[] OutfitIds = { "witch", "santa", "beanie", "party" };
        private static readonly string[] OutfitNames = { "Witch Hat", "Santa Hat", "Beanie", "Party Hat" };
        private static readonly string[] FidgetPool = { "glance", "adjust", "stretch", "tea", "look", "glint" };
        private static readonly string[] FidgetPoses =
            { "stroke", "think", "glasses", "look", "glance", "adjust", "stretch", "tea", "glint" };
        private static readonly string[] SittingStates = { "sitdown", "meditate", "sleep" };
        private static readonly string[] FallbackLines = { "Let it breathe.", "Slower.", "Less." };

        // Timing, shrinkable with RUBIN_CTX_FAST=1 for testing.
        private static double[] fidgetEvery = { 20, 55 };
        private static double[] fidgetLength = { 3.5, 7 };
        private static double[] fidgetAfterRest = { 8, 25 };
        private static int[] chatterRange = { 150, 420 };  // the Mac's "Normal"
        private static double contextCooldown = 15 * 60;

        private readonly SpriteSet sprites;
        private readonly Prefs prefs = new Prefs(false);
        private readonly LayeredForm window = new LayeredForm(false);
        private readonly Bubble bubble = new Bubble();
        private readonly Random random = new Random();
        private readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer();
        private readonly Stopwatch clock = new Stopwatch();
        private NotifyIcon tray;
        private ContextMenu menu;
        private Icon trayIcon;
        private IntPtr trayIconHandle;
        private EventWaitHandle quitSignal;
        private long ticksDone;
        private long tickCount;
        private bool quitting;

        // Geometry, in physical pixels. x is his window's left edge; bottom
        // its bottom edge, so a size change keeps his feet where they were.
        private double scaleDips = 2.5;
        private int pixel = 3;
        private int dpi = 96;
        private int x;
        private int bottom;
        private int width;
        private int height;

        // Animation.
        private string current = "idle";
        private int frameIndex;
        private int ticksOnFrame;
        private string pendingTarget;
        private string afterDrag;
        private DateTime? fidgetUntil;
        private DateTime nextFidgetAt = DateTime.MaxValue;
        private string lastFidget = "";
        private bool reduceMotion;
        private string outfit;
        private int[] shownFrame;
        private int shownHelpers = -1;
        private int shownPixel;

        // Speech.
        private DateTime nextLineAt = DateTime.MaxValue;
        private List<string> deck;
        private string deckSource;
        private bool deckRestored;
        private DateTime lastContextual = DateTime.MinValue;

        // Sessions.
        private readonly Dictionary<string, KeyValuePair<DateTime, Session>> sessionCache =
            new Dictionary<string, KeyValuePair<DateTime, Session>>(StringComparer.OrdinalIgnoreCase);
        private List<Session> sessions = new List<Session>();
        private string lastSignature = "";
        private readonly Dictionary<string, double[]> seenTurns = new Dictionary<string, double[]>();
        private readonly HashSet<string> announcedWaits = new HashSet<string>();
        private DateTime lastWince = DateTime.MinValue;
        private DateTime lastPump = DateTime.MinValue;
        private int helpers;
        private bool claudeWired;
        private bool codexWired;
        private DateTime wiredCheckedAt = DateTime.MinValue;
        private string tooltip = "";

        // Dragging.
        private bool pressed;
        private bool dragging;
        private Point pressAt;
        private Point grabOffset;

        // Updates.
        private bool updateInFlight;
        private string announcedFailedVersion;
        private DateTime nextUpdateCheck = DateTime.MaxValue;
        private Process installer;

        // ------------------------------------------------------ parity hooks
        // Filled in by App.Desk.cs (on the desktop: windows to stand on, throws,
        // strolls, music, sitting, the breath, the glow) and App.Panel.cs (the
        // companion panel and its windows, kept thoughts, Take me there,
        // settings). A partial method nobody fills in compiles to nothing.
        partial void TickDesk();                           // every 1/30 s, before Animate
        partial void SecondDesk();                         // once a second
        partial void SecondPanel();                        // once a second
        partial void AddPanelMenu(ContextMenu target);     // top of the menu
        partial void AddDeskMenu(ContextMenu target);      // after Outfit
        partial void AddSettingsMenu(ContextMenu target);  // after Start with Windows
        partial void TrayLeftClick(ref bool handled);      // unhandled: the menu opens
        partial void ClickFirst(ref bool handled);         // a click on Rick, before the nod
        partial void ToggleSit();                          // Sit with me, 25 minutes (desk)
        partial void ToggleBreath();                       // a guided minute (desk)

        // Kept by the desk side, read by the panel.
        private DateTime? sitUntil;
        private bool breathing;

        public Buddy(SpriteSet sprites)
        {
            this.sprites = sprites;
        }

        // ---------------------------------------------------------------- setup

        public void Start()
        {
            if (Environment.GetEnvironmentVariable("RUBIN_CTX_FAST") == "1")
            {
                fidgetEvery = new double[] { 5, 9 };
                fidgetLength = new double[] { 3, 5 };
                fidgetAfterRest = new double[] { 2, 4 };
                contextCooldown = 12;
            }
            string chatter = Environment.GetEnvironmentVariable("RUBIN_CHATTER");
            if (!string.IsNullOrEmpty(chatter))
            {
                string[] parts = chatter.Split('-');
                int low, high;
                if (parts.Length == 2 && int.TryParse(parts[0], out low) && int.TryParse(parts[1], out high)
                    && low > 0 && high >= low)
                    chatterRange = new int[] { low, high };
            }

            reduceMotion = MotionReduced();
            scaleDips = ChosenScale();
            outfit = CurrentOutfit();
            PlaceAtStart();

            window.MouseDown += OnMouseDown;
            window.MouseMove += OnMouseMove;
            window.MouseUp += OnMouseUp;
            window.MonitorDpiChanged += delegate { Rescale(); };
            window.Bounds = new Rectangle(x, bottom - height, width, height);
            IntPtr handle = window.Handle;  // create it before the first frame goes in
            Render(true);
            window.Show();
            window.KeepOnTop();

            SystemEvents.DisplaySettingsChanged += delegate { window.BeginInvoke(new MethodInvoker(DisplaysChanged)); };
            SystemEvents.UserPreferenceChanged += delegate { window.BeginInvoke(new MethodInvoker(RefreshTrayIcon)); };
            InstallTray();
            ListenForQuit();
            RefreshWired();

            ScheduleNextLine();
            ScheduleNextFidget();
            Greet();

            if (Paths.IsManagedInstall)
            {
                double delay;
                if (!double.TryParse(Environment.GetEnvironmentVariable("RUBIN_UPDATE_DELAY"), out delay)) delay = 45;
                nextUpdateCheck = DateTime.UtcNow.AddSeconds(delay);
            }
            Updater.CleanUpOldInstallers();

            PollSessions();
            timer.Interval = 15;
            timer.Tick += OnTimer;
            clock.Start();
            timer.Start();
            Log.Verbose("started v" + Paths.Version + " from " + Paths.ExeDir + " managed=" + Paths.IsManagedInstall);
        }

        private void Greet()
        {
            bool firstRun = !prefs.GetBool("welcomed", false);
            if (firstRun)
            {
                prefs.Set("welcomed", true);
                After(4, delegate
                {
                    if (!InQuietHour) Say("A little company. Right-click me, or my tray icon, for settings.", 0);
                });
                After(15, delegate
                {
                    if (!bubble.IsVisible && !InQuietHour) SpeakLine();
                });
            }
            // Windows asking for less motion is easy to have forgotten about;
            // say once why he's holding so still, and how to change it.
            if (reduceMotion && prefs.GetString("motion", "system") == "system" && !prefs.GetBool("motionNoted", false))
            {
                prefs.Set("motionNoted", true);
                After(firstRun ? 26 : 6, delegate
                {
                    if (!bubble.IsVisible && !InQuietHour && reduceMotion)
                        Say("Windows asks for less motion, so I\u2019m keeping still. Right-click me, Animate Him, to change that.", 9);
                });
            }
        }

        /// Run something on the UI thread after a delay.
        private void After(double seconds, MethodInvoker action)
        {
            System.Windows.Forms.Timer once = new System.Windows.Forms.Timer();
            once.Interval = Math.Max(1, (int)(seconds * 1000));
            once.Tick += delegate
            {
                once.Stop();
                once.Dispose();
                if (!quitting) action();
            };
            once.Start();
        }

        /// install.ps1 and uninstall.ps1 ask him to leave through a named event,
        /// so the tray icon goes away cleanly instead of haunting the taskbar.
        private void ListenForQuit()
        {
            try
            {
                quitSignal = new EventWaitHandle(false, EventResetMode.AutoReset,
                    "Local\\RubinBuddy-Rick-Quit-" + Paths.Tag(Paths.ExeDir));
                ThreadPool.RegisterWaitForSingleObject(quitSignal, delegate
                {
                    try { window.BeginInvoke(new MethodInvoker(Quit)); }
                    catch (Exception) { }
                }, null, Timeout.Infinite, true);
            }
            catch (Exception e)
            {
                Log.Write("quit signal: " + e.Message);
            }
        }

        // ------------------------------------------------------------- geometry

        private double ChosenScale()
        {
            string fromEnv = Environment.GetEnvironmentVariable("RUBIN_SCALE");
            double scale;
            if (!string.IsNullOrEmpty(fromEnv) && double.TryParse(fromEnv, System.Globalization.NumberStyles.Float,
                    System.Globalization.CultureInfo.InvariantCulture, out scale) && scale >= 1)
                return scale;
            string name = prefs.GetString("size", "Small");
            int index = Array.IndexOf(SizeNames, name);
            return index >= 0 ? SizeScales[index] : SizeScales[0];
        }

        private void Measure()
        {
            width = (sprites.Width + Painter.StripColumns) * pixel;
            height = sprites.Height * pixel;
        }

        private int Margin(int forDpi) { return (int)Math.Round(24 * forDpi / 96.0); }

        private void PlaceAtStart()
        {
            double savedX = prefs.GetDouble("x", double.NaN), savedBottom = prefs.GetDouble("bottom", double.NaN);
            if (!double.IsNaN(savedX) && !double.IsNaN(savedBottom))
            {
                x = (int)savedX;
                bottom = (int)savedBottom;
                dpi = DpiAtFeet();
                pixel = Painter.PixelSize(scaleDips, dpi);
                Measure();
                if (OnSomeScreen(new Rectangle(x, bottom - height, width, height), true)) return;
            }
            PlaceAtDefault();
        }

        /// Bottom-right of the main screen, just above the taskbar.
        private void PlaceAtDefault()
        {
            Rectangle area = Screen.PrimaryScreen.WorkingArea;
            dpi = Native.DpiAt(area.Right - 8, area.Bottom - 8);
            pixel = Painter.PixelSize(scaleDips, dpi);
            Measure();
            int margin = Margin(dpi);
            x = area.Right - width - margin;
            bottom = area.Bottom - margin;
        }

        private int DpiAtFeet()
        {
            return Native.DpiAt(x + (Painter.StripColumns + sprites.Width / 2) * pixel, bottom - 1);
        }

        private static bool OnSomeScreen(Rectangle rect, bool workingArea)
        {
            foreach (Screen screen in Screen.AllScreens)
            {
                if ((workingArea ? screen.WorkingArea : screen.Bounds).IntersectsWith(rect)) return true;
            }
            return false;
        }

        /// The monitor under him may have changed scale (or he moved to one
        /// that has a different one): keep one sprite pixel a whole number of
        /// screen pixels for that monitor.
        private void Rescale()
        {
            int newDpi = DpiAtFeet();
            int newPixel = Painter.PixelSize(scaleDips, newDpi);
            dpi = newDpi;
            if (newPixel == pixel) return;
            int oldWidth = width;
            bool wasInside = pixel > 0;
            pixel = newPixel;
            Measure();
            if (wasInside)
            {
                // Grow or shrink about his feet, and stay on the monitor.
                x += (oldWidth - width) / 2;
                Rectangle area = Screen.FromPoint(new Point(x + width / 2, bottom - 1)).WorkingArea;
                x = Math.Max(area.Left, Math.Min(x, area.Right - width));
            }
            Render(true);
        }

        private void DisplaysChanged()
        {
            Rescale();
            // A display unplugged can strand him. The rescue is temporary: plug
            // it back in and relaunch, and he's where you left him.
            if (!OnSomeScreen(new Rectangle(x, bottom - height, width, height), false))
            {
                PlaceAtDefault();
                Render(true);
            }
        }

        private void SavePosition()
        {
            prefs.Set("x", (double)x);
            prefs.Set("bottom", (double)bottom);
        }

        /// His sprite as speech sees it: the top trimmed to his head unless a
        /// hat is using the headroom, the helper strip left out.
        private Rectangle SpeakerRect()
        {
            int top = bottom - height;
            if (outfit == null) top += Math.Max(0, sprites.Headroom - 1) * pixel;
            int left = x + Painter.StripColumns * pixel;
            return new Rectangle(left, top, sprites.Width * pixel, bottom - top);
        }

        // ------------------------------------------------------------ the clock

        private void OnTimer(object sender, EventArgs e)
        {
            // The window timer only promises ~15.6 ms steps; count real time
            // so a frame's hold lasts the same number of 1/30 s ticks as on Mac.
            long due = clock.ElapsedMilliseconds * TicksPerSecond / 1000;
            long behind = due - ticksDone;
            if (behind > 8)
            {
                ticksDone = due - 8;  // waking from sleep: don't fast-forward
                behind = 8;
            }
            for (; behind > 0; behind--)
            {
                ticksDone++;
                Tick();
            }
        }

        private void Tick()
        {
            tickCount++;
            bubble.Tick();
            if (tickCount % TicksPerSecond == 0) EverySecond();
            Fidget();
            TickDesk();
            Animate();
        }

        private void EverySecond()
        {
            long seconds = tickCount / TicksPerSecond;
            PollSessions();
            DateTime now = DateTime.UtcNow;
            if (now >= nextLineAt)
            {
                if (!bubble.IsVisible && !InQuietHour && !dragging) SpeakLine();
                ScheduleNextLine();
            }
            if (seconds % 5 == 0) window.KeepOnTop();
            if (seconds % 30 == 0) RefreshWired();
            if (seconds % 60 == 0)
            {
                reduceMotion = MotionReduced();
                string wearing = CurrentOutfit();
                if (wearing != outfit)
                {
                    outfit = wearing;
                    Render(true);
                }
            }
            UpdateTooltip();
            if (now >= nextUpdateCheck)
            {
                nextUpdateCheck = now.AddHours(6);
                if (prefs.GetBool("autoUpdate", true)) CheckForUpdates(false);
            }
            SecondDesk();
            SecondPanel();
        }

        // ------------------------------------------------------------ animation

        private Animation CurrentAnimation
        {
            get
            {
                Animation animation;
                if (sprites.Animations.TryGetValue(current, out animation)) return animation;
                return sprites.Animations["idle"];
            }
        }

        private static bool Contains(string[] list, string item) { return Array.IndexOf(list, item) >= 0; }

        /// Ask for an animation. Inserts the shades-up/shades-down gesture when
        /// the target's shades don't match where they are now, and routes into
        /// and out of sitting through sitdown/standup. Same rules as the Mac.
        private void Request(string name)
        {
            Animation target;
            if (!sprites.Animations.TryGetValue(name, out target)) return;
            // Held up in the air, the body is busy; it plays once he's down.
            if (dragging && (current == "grabbed" || current == "held"))
            {
                afterDrag = name;
                return;
            }
            if (reduceMotion)
            {
                string resting = name;
                HashSet<string> visited = new HashSet<string>();
                Animation step;
                while (sprites.Animations.TryGetValue(resting, out step) && step.Next != null && !visited.Contains(step.Next))
                {
                    visited.Add(resting);
                    resting = step.Next;
                }
                pendingTarget = null;
                Play(resting);
                return;
            }

            // Leaving the floor: anything that isn't sitting goes through standup.
            if (Contains(SittingStates, current) && !Contains(SittingStates, name) && name != "standup")
            {
                pendingTarget = name == "idle" ? null : name;  // standup resolves to idle itself
                Play("standup");
                return;
            }
            string here = CurrentAnimation.Shades;

            // Taking the floor: meditating and sleeping begin by sitting down,
            // and if the shades are up they come down first.
            if ((name == "meditate" || name == "sleep") && !Contains(SittingStates, current))
            {
                string down = here == "up" ? sprites.Transition("up", "down") : null;
                if (down != null)
                {
                    pendingTarget = name;
                    Play(down);
                }
                else
                {
                    pendingTarget = name == "meditate" ? null : name;
                    Play("sitdown");
                }
                return;
            }

            if (target.IsTransition)
            {
                // Asked to move the shades where they already are: skip the
                // gesture and go straight to where it would have landed.
                if (target.Shades == here)
                {
                    if (target.Next != null) Play(target.Next);
                    return;
                }
            }
            else if (target.Shades != here)
            {
                string bridge = sprites.Transition(here, target.Shades);
                if (bridge != null)
                {
                    pendingTarget = name;
                    Play(bridge);
                    return;
                }
            }
            pendingTarget = null;
            Play(name);
        }

        private void Play(string name)
        {
            if (!sprites.Animations.ContainsKey(name)) return;
            Log.Verbose("play " + current + " -> " + name);
            current = name;
            frameIndex = 0;
            ticksOnFrame = 0;
            Render(false);
        }

        private void Animate()
        {
            if (reduceMotion) return;
            Animation animation = CurrentAnimation;
            if (animation.Frames.Count == 0) return;
            if (frameIndex >= animation.Frames.Count) frameIndex = 0;
            ticksOnFrame++;
            if (ticksOnFrame < Math.Max(1, animation.Frames[frameIndex].Hold)) return;
            ticksOnFrame = 0;
            frameIndex++;
            if (frameIndex >= animation.Frames.Count)
            {
                frameIndex = 0;
                if (pendingTarget != null)
                {
                    // Through Request, not Play: the pending step may itself
                    // need a bridge (standup into "look" must raise the shades).
                    string pending = pendingTarget;
                    pendingTarget = null;
                    Request(pending);
                    return;
                }
                if (animation.Next != null)
                {
                    // A one-shot ending in idle goes back to whatever he should
                    // be doing: an agent's state, usually.
                    if (animation.Next == "idle") Request(RestingPose());
                    else Play(animation.Next);
                    return;
                }
            }
            Render(false);
        }

        private void Render(bool force)
        {
            Animation animation = CurrentAnimation;
            if (animation.Frames.Count == 0) return;
            Frame frame = animation.Frames[Math.Min(frameIndex, animation.Frames.Count - 1)];
            int[] pixels = frame.Wearing(outfit);
            int dots = Math.Min(helpers, Painter.MaxDots);
            if (!force && pixels == shownFrame && dots == shownHelpers && pixel == shownPixel) return;
            int w, h;
            int[] canvas = Painter.Render(sprites, pixels, pixel, dots, out w, out h);
            width = w;
            height = h;
            if (window.IsHandleCreated) window.Present(canvas, w, h, x, bottom - h);
            shownFrame = pixels;
            shownHelpers = dots;
            shownPixel = pixel;
        }

        /// Idle fidgets: only ever started from idle, so returning to his
        /// resting pose when one ends is always right.
        private void Fidget()
        {
            DateTime now = DateTime.UtcNow;
            if (fidgetUntil.HasValue)
            {
                if (now < fidgetUntil.Value) return;
                fidgetUntil = null;
                // Only reel him in if he's still doing the fidget.
                if (Contains(FidgetPoses, current)) Request(RestingPose());
                ScheduleNextFidget();
                return;
            }
            if (current != "idle" || now < nextFidgetAt || reduceMotion || dragging) return;
            // Never the same gesture twice running.
            List<string> pool = new List<string>();
            foreach (string gesture in FidgetPool)
            {
                if (gesture != lastFidget && sprites.Animations.ContainsKey(gesture)) pool.Add(gesture);
            }
            if (pool.Count == 0) return;
            string pick = pool[random.Next(pool.Count)];
            lastFidget = pick;
            fidgetUntil = now.AddSeconds(Between(fidgetLength));
            Request(pick);
        }

        /// Windows' "Animation effects" switch is its Reduce Motion (browsers map
        /// prefers-reduced-motion to it), so by default he holds still when it's
        /// off. The menu's "Animate Him" overrides that either way.
        private bool MotionReduced()
        {
            string choice = prefs.GetString("motion", "system");
            if (choice == "on") return false;
            if (choice == "off") return true;
            return Native.ReduceMotion();
        }

        private void ToggleMotion()
        {
            bool animate = reduceMotion;  // currently still: the click asks for motion
            prefs.Set("motion", animate ? "on" : "off");
            reduceMotion = !animate;
            fidgetUntil = null;
            ScheduleNextFidget();
            Request(RestingPose());
            Render(true);
        }

        private double Between(double[] range)
        {
            return range[0] + random.NextDouble() * (range[1] - range[0]);
        }

        private void ScheduleNextFidget()
        {
            nextFidgetAt = DateTime.UtcNow.AddSeconds(Between(fidgetEvery));
        }

        /// What he should be doing when nothing in particular is happening.
        private string RestingPose()
        {
            string pose = sessions.Count > 0 ? AgentPose(sessions[0]) : "idle";
            return pose == "nod" ? "idle" : pose;
        }

        private static string AgentPose(Session session)
        {
            switch (session.EffectivePhase(UnixNow()))
            {
                case "waiting": return "glasses";
                case "working": return session.Event == "UserPromptSubmit" ? "think" : "stroke";
                case "ready": return "nod";
            }
            return "idle";
        }

        public static double UnixNow()
        {
            return (DateTime.UtcNow - new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc)).TotalSeconds;
        }

        // -------------------------------------------------------------- outfits

        /// A witch's hat the last week of October, a Santa hat around
        /// Christmas, a party hat for New Year's, a beanie the rest of winter.
        public static string SeasonalOutfit(DateTime date)
        {
            int month = date.Month, day = date.Day;
            if (month == 10 && day >= 25) return "witch";
            if (month == 12 && day >= 20 && day <= 26) return "santa";
            if ((month == 12 && day == 31) || (month == 1 && day == 1)) return "party";
            if (month == 12 || month == 1 || month == 2) return "beanie";
            return null;
        }

        /// RUBIN_DATE=YYYY-MM-DD pretends it's another day.
        public static DateTime Today()
        {
            string fake = Environment.GetEnvironmentVariable("RUBIN_DATE");
            DateTime date;
            if (!string.IsNullOrEmpty(fake) && DateTime.TryParseExact(fake, "yyyy-MM-dd",
                    System.Globalization.CultureInfo.InvariantCulture, System.Globalization.DateTimeStyles.None, out date))
                return date;
            return DateTime.Now;
        }

        private string CurrentOutfit()
        {
            string choice = prefs.GetString("outfit", "seasonal");
            if (choice == "seasonal") return SeasonalOutfit(Today());
            if (choice == "none") return null;
            return choice;
        }

        // ---------------------------------------------------------------- mouse

        private void OnMouseDown(object sender, MouseEventArgs e)
        {
            if (e.Button != MouseButtons.Left) return;
            pressed = true;
            dragging = false;
            pressAt = Cursor.Position;
            grabOffset = new Point(pressAt.X - x, pressAt.Y - (bottom - height));
            bubble.Hide();
        }

        private void OnMouseMove(object sender, MouseEventArgs e)
        {
            if (!pressed) return;
            Point cursor = Cursor.Position;
            if (!dragging)
            {
                Size slop = SystemInformation.DragSize;
                if (Math.Abs(cursor.X - pressAt.X) <= slop.Width && Math.Abs(cursor.Y - pressAt.Y) <= slop.Height) return;
                dragging = true;
                PickedUp();
            }
            int left = cursor.X - grabOffset.X, top = cursor.Y - grabOffset.Y;
            // Crossing between monitors works; vanishing off all of them doesn't.
            if (!OnSomeScreen(new Rectangle(left, top, width, height), false)) return;
            x = left;
            bottom = top + height;
            window.MoveTo(left, top);
        }

        private void OnMouseUp(object sender, MouseEventArgs e)
        {
            if (e.Button == MouseButtons.Right)
            {
                ShowMenu();
                return;
            }
            if (e.Button != MouseButtons.Left || !pressed) return;
            pressed = false;
            if (!dragging)
            {
                Clicked();
                return;
            }
            dragging = false;
            Dropped();
        }

        private void Clicked()
        {
            bool handled = false;
            ClickFirst(ref handled);
            if (handled) return;
            // Waiting on you, eyes on you: a nod would drop the shades and lose
            // the waiting posture.
            if (current != "look") Request("nod");
            SpeakLine();
            ScheduleNextLine();
        }

        private void PickedUp()
        {
            afterDrag = null;
            fidgetUntil = null;
            if (!reduceMotion && sprites.Animations.ContainsKey("grabbed"))
            {
                pendingTarget = null;
                Play("grabbed");
            }
        }

        private void Dropped()
        {
            Rescale();
            SavePosition();
            string next = afterDrag ?? RestingPose();
            afterDrag = null;
            if (reduceMotion || !sprites.Animations.ContainsKey("touchdown"))
            {
                Request(next);
            }
            else
            {
                Play("touchdown");
                pendingTarget = next;
            }
            ScheduleNextFidget();
        }

        // --------------------------------------------------------------- speech

        private bool InQuietHour
        {
            get { return UnixNow() < prefs.GetDouble("quietUntil", 0); }
        }

        private void ScheduleNextLine()
        {
            nextLineAt = DateTime.UtcNow.AddSeconds(chatterRange[0] + random.Next(chatterRange[1] - chatterRange[0] + 1));
        }

        /// Re-read on every line, so edits to lines.txt land without a restart.
        private List<string> Lines()
        {
            List<string> lines = new List<string>();
            try
            {
                foreach (string raw in File.ReadAllText(Paths.LinesFile, Encoding.UTF8).Split('\n'))
                {
                    string line = raw.Trim();
                    if (line.Length > 0 && !line.StartsWith("#", StringComparison.Ordinal)) lines.Add(line);
                }
            }
            catch (Exception) { }
            if (lines.Count == 0) lines.AddRange(FallbackLines);
            return lines;
        }

        /// lines.txt grouped by its "# \u2500\u2500 Theme \u2500\u2500" headers, keyed lowercase.
        private Dictionary<string, List<string>> LineGroups()
        {
            Dictionary<string, List<string>> groups = new Dictionary<string, List<string>>();
            try
            {
                string group = "";
                foreach (string raw in File.ReadAllText(Paths.LinesFile, Encoding.UTF8).Split('\n'))
                {
                    string line = raw.Trim();
                    if (line.StartsWith("#", StringComparison.Ordinal))
                    {
                        if (line.Contains("\u2500\u2500"))
                        {
                            string name = line.Replace("#", "").Replace("\u2500", "").Trim();
                            if (name.Length > 0) group = name.ToLowerInvariant();
                        }
                        continue;
                    }
                    if (line.Length == 0) continue;
                    List<string> members;
                    if (!groups.TryGetValue(group, out members))
                    {
                        members = new List<string>();
                        groups[group] = members;
                    }
                    members.Add(line);
                }
            }
            catch (Exception) { }
            return groups;
        }

        /// Stable across launches; FNV-1a, like the Mac.
        private static string StableHash(string s)
        {
            ulong h = 0xcbf29ce484222325UL;
            foreach (byte b in Encoding.UTF8.GetBytes(s))
            {
                h ^= b;
                h = unchecked(h * 0x100000001B3UL);
            }
            return h.ToString("x");
        }

        /// Deals from a shuffled deck, so every line plays before any repeats,
        /// across restarts too. Reshuffles when lines.txt changes.
        private void SpeakLine()
        {
            List<string> all = Lines();
            string hash = StableHash(string.Join("\n", all.ToArray()));
            if (!deckRestored)
            {
                deckRestored = true;
                if (prefs.GetString("deckSource", null) == hash)
                {
                    List<string> saved = prefs.GetList("deck");
                    if (saved.Count > 0)
                    {
                        deck = saved;
                        deckSource = hash;
                    }
                }
            }
            if (deck == null || deck.Count == 0 || hash != deckSource)
            {
                deckSource = hash;
                deck = new List<string>(all);
                for (int i = deck.Count - 1; i > 0; i--)
                {
                    int j = random.Next(i + 1);
                    string swap = deck[i];
                    deck[i] = deck[j];
                    deck[j] = swap;
                }
            }
            string line = deck[deck.Count - 1];
            deck.RemoveAt(deck.Count - 1);
            prefs.Set("deck", deck);
            prefs.Set("deckSource", hash);
            NoteSpoken(line);
            Say(line, 0);
        }

        private void NoteSpoken(string line)
        {
            prefs.Set("lastSaid", line);
            List<string> recent = prefs.GetList("recentLines");
            recent.Add(line);
            if (recent.Count > 50) recent.RemoveRange(0, recent.Count - 50);
            prefs.Set("recentLines", recent);
        }

        private bool CanSpeakContextual()
        {
            return !bubble.IsVisible && !InQuietHour && !dragging
                && (DateTime.UtcNow - lastContextual).TotalSeconds >= contextCooldown;
        }

        /// A line from the named theme groups; the moment picks the theme.
        private void SpeakContextual(params string[] groupNames)
        {
            Dictionary<string, List<string>> groups = LineGroups();
            List<string> pool = new List<string>();
            foreach (string name in groupNames)
            {
                List<string> members;
                if (groups.TryGetValue(name, out members)) pool.AddRange(members);
            }
            if (pool.Count == 0) pool = Lines();
            List<string> recent = prefs.GetList("recentLines");
            List<string> fresh = pool.FindAll(delegate(string l) { return !recent.Contains(l); });
            string line;
            if (fresh.Count > 0)
            {
                line = fresh[random.Next(fresh.Count)];
            }
            else
            {
                line = pool[0];
                int oldest = int.MaxValue;
                foreach (string candidate in pool)
                {
                    int seen = recent.LastIndexOf(candidate);
                    if (seen < oldest) { oldest = seen; line = candidate; }
                }
            }
            NoteSpoken(line);
            Say(line, 0);
            lastContextual = DateTime.UtcNow;
            ScheduleNextLine();
        }

        /// Say something specific, rather than a line from the deck.
        private void Say(string text, double seconds)
        {
            if (quitting) return;
            Rectangle speaker = SpeakerRect();
            Rectangle area = Screen.FromPoint(new Point(speaker.Left + speaker.Width / 2, speaker.Bottom - 1)).WorkingArea;
            window.KeepOnTop();
            bubble.Show(text, speaker, area, dpi / 96.0, pixel, seconds);
        }

        private void SaySomething()
        {
            SpeakLine();
            ScheduleNextLine();
        }

        // ------------------------------------------------------------- sessions

        private void PollSessions()
        {
            string dir = Paths.Sessions;
            string[] files;
            try { files = Directory.Exists(dir) ? Directory.GetFiles(dir, "*.json") : new string[0]; }
            catch (Exception) { files = new string[0]; }
            HashSet<string> present = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (string file in files)
            {
                if (!file.EndsWith(".json", StringComparison.OrdinalIgnoreCase)) continue;
                present.Add(file);
                try
                {
                    DateTime stamp = File.GetLastWriteTimeUtc(file);
                    KeyValuePair<DateTime, Session> cached;
                    if (sessionCache.TryGetValue(file, out cached) && cached.Key == stamp) continue;
                    Session session = ReadSession(file);
                    if (session == null) sessionCache.Remove(file);
                    else sessionCache[file] = new KeyValuePair<DateTime, Session>(stamp, session);
                }
                catch (Exception) { }
            }
            foreach (string gone in new List<string>(sessionCache.Keys))
            {
                if (!present.Contains(gone)) sessionCache.Remove(gone);
            }

            List<Session> all = new List<Session>();
            foreach (KeyValuePair<DateTime, Session> entry in sessionCache.Values) all.Add(entry.Value);
            double now = UnixNow();
            sessions = Session.Ordered(all, now);

            int working = 0;
            foreach (Session s in sessions)
            {
                if (s.EffectivePhase(now) != "unknown") working += s.Helpers;
            }
            if (working != helpers)
            {
                helpers = working;
                Render(false);
            }

            ReactToTurns(all);
            AnnouncePermissionWaits(now);

            Session top = sessions.Count > 0 ? sessions[0] : null;
            string signature = top == null ? "none"
                : top.Id + ":" + top.EffectivePhase(now) + ":" + top.Updated.ToString("R");
            if (signature == lastSignature) return;
            lastSignature = signature;
            if (top == null)
            {
                if (current != "idle" && pendingTarget != "idle") Request("idle");
                return;
            }
            string pose = AgentPose(top);
            NoteStateEvent(pose);
            if (pose != current && pose != pendingTarget && pose != afterDrag) Request(pose);
        }

        private static Session ReadSession(string file)
        {
            using (FileStream stream = new FileStream(file, FileMode.Open, FileAccess.Read,
                FileShare.ReadWrite | FileShare.Delete))
            {
                if (stream.Length > 64 * 1024) return null;
                using (StreamReader reader = new StreamReader(stream, Encoding.UTF8))
                {
                    return Session.FromJson(Json.Parse(reader.ReadToEnd()) as JObject);
                }
            }
        }

        /// Real activity trumps fidgeting; coming to rest invites one soon.
        private void NoteStateEvent(string pose)
        {
            DateTime now = DateTime.UtcNow;
            fidgetUntil = null;
            if (pose == "nod" || pose == "idle") nextFidgetAt = now.AddSeconds(Between(fidgetAfterRest));
            else ScheduleNextFidget();
            // A finished turn sometimes earns a Finishing line; only sometimes,
            // and never twice inside the cooldown.
            if (pose == "nod" && CanSpeakContextual() && random.Next(3) == 0) SpeakContextual("finishing");
        }

        /// A permission wait gets a word naming the project, once per wait.
        private void AnnouncePermissionWaits(double now)
        {
            Session announce = null;
            HashSet<string> waiting = new HashSet<string>();
            foreach (Session s in sessions)
            {
                if (s.EffectivePhase(now) != "waiting" || s.Detail != "Permission requested") continue;
                waiting.Add(s.Id);
                if (!announcedWaits.Contains(s.Id) && announce == null) announce = s;
            }
            announcedWaits.IntersectWith(waiting);
            if (announce == null) return;
            announcedWaits.Add(announce.Id);
            if (InQuietHour || dragging) return;
            Say(announce.AgentName + "\u2019s asking you something in " + announce.Project + ".", 8);
        }

        /// A command failed: a wince. The first success after failures: a fist
        /// pump. Once per event, spaced out, and only when he's free to.
        private void ReactToTurns(List<Session> all)
        {
            bool wince = false, pump = false;
            HashSet<string> ids = new HashSet<string>();
            foreach (Session s in all)
            {
                ids.Add(s.Id);
                double[] seen;
                if (seenTurns.TryGetValue(s.Id, out seen))
                {
                    if (s.FailedAt > seen[0]) wince = true;
                    if (s.RecoveredAt > seen[1]) pump = true;
                }
                seenTurns[s.Id] = new double[] { s.FailedAt, s.RecoveredAt };  // first sight: history, not news
            }
            foreach (string id in new List<string>(seenTurns.Keys))
            {
                if (!ids.Contains(id)) seenTurns.Remove(id);
            }
            if (!(wince || pump) || dragging || reduceMotion || Contains(SittingStates, current)) return;
            DateTime now = DateTime.UtcNow;
            string reaction;
            if (pump && (now - lastPump).TotalSeconds > 60 && sprites.Animations.ContainsKey("fistpump"))
            {
                reaction = "fistpump";
                lastPump = now;
            }
            else if (wince && (now - lastWince).TotalSeconds > 25 && sprites.Animations.ContainsKey("wince"))
            {
                reaction = "wince";
                lastWince = now;
            }
            else
            {
                return;
            }
            fidgetUntil = null;
            ScheduleNextFidget();
            Request(reaction);
        }

        private void RefreshWired()
        {
            claudeWired = HookWiring.IsWired("claude");
            codexWired = HookWiring.IsWired("codex");
            wiredCheckedAt = DateTime.UtcNow;
        }

        private string SessionTitle()
        {
            if (sessions.Count == 0)
                return claudeWired || codexWired ? "Waiting for session activity" : "Keeping you company";
            Session s = sessions[0];
            switch (s.EffectivePhase(UnixNow()))
            {
                case "waiting": return s.AgentName + " needs you (" + s.Project + ")";
                case "working": return s.AgentName + " is working (" + s.Project + ")";
                case "ready": return "Ready for your review (" + s.Project + ")";
                case "unknown": return "Check your " + s.AgentName + " session";
            }
            return s.AgentName + " is connected";
        }

        private void UpdateTooltip()
        {
            if (tray == null) return;
            string text = "Rick \u00B7 " + SessionTitle();
            if (helpers > 0) text += helpers == 1 ? " \u00B7 1 helper" : " \u00B7 " + helpers + " helpers";
            if (text.Length > 63) text = text.Substring(0, 62) + "\u2026";  // the tray's hard limit
            if (text == tooltip) return;
            tooltip = text;
            tray.Text = text;
        }

        // ----------------------------------------------------------------- tray

        private void InstallTray()
        {
            menu = new ContextMenu();
            menu.Popup += delegate { BuildMenu(); };
            BuildMenu();
            tray = new NotifyIcon();
            tray.ContextMenu = menu;
            tray.Text = "Rick";
            RefreshTrayIcon();
            tray.MouseClick += delegate(object sender, MouseEventArgs e)
            {
                if (e.Button != MouseButtons.Left) return;
                bool handled = false;
                TrayLeftClick(ref handled);
                if (!handled) ShowMenu();
            };
            tray.Visible = true;
            UpdateTooltip();
        }

        /// The menu bar silhouette, recoloured for the taskbar it sits on.
        private void RefreshTrayIcon()
        {
            if (tray == null) return;
            Icon previous = trayIcon;
            IntPtr previousHandle = trayIconHandle;
            int size = Math.Max(16, SystemInformation.SmallIconSize.Width);
            using (Bitmap bitmap = TrayBitmap(sprites, size, TaskbarIsLight()))
            {
                trayIconHandle = bitmap.GetHicon();
                trayIcon = Icon.FromHandle(trayIconHandle);
            }
            tray.Icon = trayIcon;
            if (previous != null) previous.Dispose();
            if (previousHandle != IntPtr.Zero) Native.DestroyIcon(previousHandle);
        }

        public static bool TaskbarIsLight()
        {
            try
            {
                using (RegistryKey key = Registry.CurrentUser.OpenSubKey(
                    "Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize"))
                {
                    object value = key == null ? null : key.GetValue("SystemUsesLightTheme");
                    return value is int && (int)value == 1;
                }
            }
            catch (Exception)
            {
                return false;
            }
        }

        public static Bitmap TrayBitmap(SpriteSet sprites, int size, bool lightTaskbar)
        {
            int[] output = new int[size * size];
            int color = lightTaskbar ? Painter.Ink : unchecked((int)0xFFF6F3EC);
            if (sprites.MenuIcon != null)
            {
                int n = sprites.MenuIconSize;
                for (int y = 0; y < size; y++)
                {
                    for (int x = 0; x < size; x++)
                    {
                        int source = sprites.MenuIcon[(y * n / size) * n + (x * n / size)];
                        int alpha = (source >> 24) & 0xFF;
                        if (alpha > 0) output[y * size + x] = (alpha << 24) | (color & 0xFFFFFF);
                    }
                }
            }
            else
            {
                Painter.Fill(output, size, size / 4, size / 4, size / 2, size / 2, color);
            }
            return Pixels.ToBitmap(output, size, size);
        }

        /// The same menu from the tray icon and from right-clicking him.
        private void ShowMenu()
        {
            try
            {
                // NotifyIcon's own routine: it brings its hidden window forward
                // first, so the menu closes when you click elsewhere.
                MethodInfo show = typeof(NotifyIcon).GetMethod("ShowContextMenu", BindingFlags.Instance | BindingFlags.NonPublic);
                if (show != null)
                {
                    show.Invoke(tray, null);
                    return;
                }
            }
            catch (Exception) { }
            Native.SetForegroundWindow(window.Handle);
            menu.Show(window, window.PointToClient(Cursor.Position));
        }

        private MenuItem Item(string text, EventHandler onClick, bool check)
        {
            MenuItem item = new MenuItem(text, onClick);
            item.Checked = check;
            return item;
        }

        private void BuildMenu()
        {
            menu.MenuItems.Clear();
            RefreshWired();
            AddPanelMenu(menu);
            menu.MenuItems.Add(Item("Say Something", delegate { SaySomething(); }, false));

            MenuItem size = new MenuItem("Size");
            for (int i = 0; i < SizeNames.Length; i++)
            {
                int index = i;
                MenuItem choice = Item(SizeNames[i], delegate { SetSize(index); }, Math.Abs(SizeScales[i] - scaleDips) < 0.01);
                choice.RadioCheck = true;
                size.MenuItems.Add(choice);
            }
            menu.MenuItems.Add(size);
            menu.MenuItems.Add(Item("Animate Him", delegate { ToggleMotion(); }, !reduceMotion));

            if (InQuietHour)
            {
                int left = Math.Max(1, (int)((prefs.GetDouble("quietUntil", 0) - UnixNow()) / 60) + 1);
                menu.MenuItems.Add(Item("End Quiet (" + left + "m left)", delegate { ToggleQuiet(); }, true));
            }
            else
            {
                menu.MenuItems.Add(Item("A Little Quiet (1 hour)", delegate { ToggleQuiet(); }, false));
            }

            MenuItem outfits = new MenuItem("Outfit");
            string chosen = prefs.GetString("outfit", "seasonal");
            string inSeason = SeasonalOutfit(Today());
            int seasonIndex = inSeason == null ? -1 : Array.IndexOf(OutfitIds, inSeason);
            AddOutfit(outfits, "seasonal", seasonIndex >= 0 ? "Seasonal (" + OutfitNames[seasonIndex] + " now)" : "Seasonal", chosen);
            AddOutfit(outfits, "none", "None", chosen);
            outfits.MenuItems.Add("-");
            for (int i = 0; i < OutfitIds.Length; i++) AddOutfit(outfits, OutfitIds[i], OutfitNames[i], chosen);
            menu.MenuItems.Add(outfits);
            AddDeskMenu(menu);

            menu.MenuItems.Add("-");
            menu.MenuItems.Add(Item("Follow Claude Code", delegate { ToggleFollow("claude"); }, claudeWired));
            menu.MenuItems.Add(Item("Follow Codex", delegate { ToggleFollow("codex"); }, codexWired));
            menu.MenuItems.Add(Item("Start with Windows", delegate { ToggleStartup(); }, StartupEnabled));
            AddSettingsMenu(menu);

            menu.MenuItems.Add("-");
            MenuItem version = new MenuItem("Version " + Paths.Version + (Paths.IsManagedInstall ? "" : " (dev build)"));
            version.Enabled = false;
            menu.MenuItems.Add(version);
            menu.MenuItems.Add(Item("Auto-Update", delegate { prefs.Set("autoUpdate", !prefs.GetBool("autoUpdate", true)); },
                prefs.GetBool("autoUpdate", true)));
            menu.MenuItems.Add(Item("Check for Updates", delegate { Say("Checking...", 0); CheckForUpdates(true); }, false));

            menu.MenuItems.Add("-");
            menu.MenuItems.Add(Item("Bring Him Back", delegate { BringBack(); }, false));
            if (File.Exists(Path.Combine(Paths.ExeDir, "uninstall.ps1")))
                menu.MenuItems.Add(Item("Uninstall Rick\u2026", delegate { Uninstall(); }, false));
            menu.MenuItems.Add(Item("Quit Rick", delegate { Quit(); }, false));
        }

        private void AddOutfit(MenuItem parent, string id, string title, string chosen)
        {
            string value = id;
            MenuItem item = Item(title, delegate
            {
                prefs.Set("outfit", value);
                outfit = CurrentOutfit();
                Render(true);
            }, chosen == id);
            item.RadioCheck = true;
            parent.MenuItems.Add(item);
        }

        private void SetSize(int index)
        {
            prefs.Set("size", SizeNames[index]);
            scaleDips = SizeScales[index];
            bubble.Hide();
            Rescale();
            SavePosition();
        }

        /// One click before a call; it restores itself.
        private void ToggleQuiet()
        {
            prefs.Set("quietUntil", InQuietHour ? 0 : UnixNow() + 60 * 60);
            bubble.Hide();
        }

        private void BringBack()
        {
            bubble.Hide();
            PlaceAtDefault();
            SavePosition();
            Render(true);
            window.KeepOnTop();
            Request("glasses");
        }

        private static bool StartupEnabled
        {
            get
            {
                try
                {
                    using (RegistryKey key = Registry.CurrentUser.OpenSubKey(RunKey))
                    {
                        return key != null && key.GetValue(RunValue) != null;
                    }
                }
                catch (Exception)
                {
                    return false;
                }
            }
        }

        private void ToggleStartup()
        {
            try
            {
                bool on = StartupEnabled;
                using (RegistryKey key = Registry.CurrentUser.CreateSubKey(RunKey))
                {
                    if (on) key.DeleteValue(RunValue, false);
                    else key.SetValue(RunValue, "\"" + Paths.ExePath + "\"");
                }
            }
            catch (Exception e)
            {
                Log.Write("startup toggle: " + e.Message);
                Say("Couldn't change that. Windows said no.", 0);
            }
        }

        private void ToggleFollow(string provider)
        {
            bool wasWired = HookWiring.IsWired(provider);
            WiringResult result = HookWiring.Apply(provider, !wasWired, Paths.ExePath);
            bool nowWired = HookWiring.IsWired(provider);
            RefreshWired();
            if (!result.Ok)
            {
                Log.Write("hooks: " + result.Message);
                Say("That didn\u2019t take. Your settings were kept.", 0);
                return;
            }
            // Believe the file, not the result.
            if (!wasWired && nowWired)
            {
                if (provider == "codex")
                {
                    Say("Almost there. Open /hooks in Codex and trust my hooks, then start a new session.", 9);
                    Tell("One more step in Codex",
                        "Rick\u2019s hooks are configured. In Codex, open /hooks to review and trust them, then open a new session.\n\n"
                        + "Rick only keeps session status and the project folder name; he does not save prompts or transcripts.");
                }
                else
                {
                    Say("Following. Open a fresh session.", 0);
                }
            }
            else if (wasWired && !nowWired)
            {
                Say(provider == "codex" ? "No longer following Codex." : "Not following.", 0);
            }
            else
            {
                Say("That didn\u2019t take. Your settings were kept.", 0);
            }
        }

        /// A message box that comes up in front, though he never takes focus.
        private static DialogResult Tell(string title, string text, MessageBoxButtons buttons = MessageBoxButtons.OK,
            MessageBoxIcon icon = MessageBoxIcon.Information)
        {
            using (Form owner = new Form())
            {
                owner.TopMost = true;
                owner.ShowInTaskbar = false;
                owner.FormBorderStyle = FormBorderStyle.None;
                owner.StartPosition = FormStartPosition.Manual;
                owner.Location = new Point(-32000, -32000);
                owner.Size = new Size(1, 1);
                owner.Show();
                owner.Activate();
                return MessageBox.Show(owner, text, title, buttons, icon);
            }
        }

        private void Uninstall()
        {
            string script = Path.Combine(Paths.ExeDir, "uninstall.ps1");
            if (Tell("Uninstall Rick",
                    "Remove Rick from this PC?\n\nHis hooks come out of Claude Code and Codex (yours stay), "
                    + "he stops starting with Windows, and his folder is deleted.",
                    MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes)
                return;
            try
            {
                ProcessStartInfo info = new ProcessStartInfo(Updater.PowerShellPath(),
                    "-NoProfile -ExecutionPolicy Bypass -File \"" + script + "\" -Pause");
                info.UseShellExecute = true;  // its own console, so the goodbye is visible
                info.WorkingDirectory = Path.GetTempPath();
                Process.Start(info);
                Quit();
            }
            catch (Exception e)
            {
                Log.Write("uninstall: " + e.Message);
                Say("Couldn\u2019t start the uninstaller.", 0);
            }
        }

        private void Quit()
        {
            if (quitting) return;
            quitting = true;
            try
            {
                timer.Stop();
                bubble.Hide();
                if (tray != null)
                {
                    tray.Visible = false;
                    tray.Dispose();
                }
            }
            catch (Exception) { }
            Application.ExitThread();
        }

        // -------------------------------------------------------------- updates

        private void CheckForUpdates(bool userAsked)
        {
            if (updateInFlight) return;
            string branch = Updater.Branch();
            ThreadPool.QueueUserWorkItem(delegate
            {
                string remote = Updater.FetchLatest(branch);
                try { window.BeginInvoke(new MethodInvoker(delegate { UpdateFetched(remote, branch, userAsked); })); }
                catch (Exception) { }
            });
        }

        private void UpdateFetched(string remote, string branch, bool userAsked)
        {
            Log.Verbose("update check: remote=" + (remote ?? "none") + " local=" + Paths.Version);
            if (remote == null)
            {
                if (userAsked) Say("Couldn\u2019t reach the update server.", 0);
                return;
            }
            if (!Updater.IsNewer(remote, Paths.Version))
            {
                if (userAsked) Say("You\u2019re on the latest. " + Paths.Version, 0);
                return;
            }
            if (!Paths.IsManagedInstall)
            {
                if (userAsked) Say(remote + " is out. Developer build \u2014 rebuild from source.", 0);
                return;
            }
            if (updateInFlight) return;
            updateInFlight = true;
            if (userAsked || announcedFailedVersion != remote) Say("New version, " + remote + ". Updating.", 0);
            // Let the bubble land before the installer stops him.
            After(3, delegate
            {
                string error;
                installer = Updater.RunInstaller(branch, out error);
                if (installer == null)
                {
                    UpdateFailed(remote, userAsked, error ?? "Update failed.");
                    return;
                }
                installer.Exited += delegate
                {
                    int code = 0;
                    try { code = installer.ExitCode; }
                    catch (Exception) { }
                    if (code == 0) return;  // success replaces this process anyway
                    try
                    {
                        window.BeginInvoke(new MethodInvoker(delegate
                        {
                            UpdateFailed(remote, userAsked, "Update failed. Run the install command again.");
                        }));
                    }
                    catch (Exception) { }
                };
            });
        }

        /// Tell the user once per broken version; retries stay silent.
        private void UpdateFailed(string remote, bool userAsked, string message)
        {
            updateInFlight = false;
            bool alreadyAnnounced = announcedFailedVersion == remote;
            announcedFailedVersion = remote;
            Log.Write("update failed for " + remote + ": " + message);
            if (userAsked || !alreadyAnnounced) Say(message, 0);
        }
    }
}
