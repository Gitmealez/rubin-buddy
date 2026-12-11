// What Rick does on the desktop, the Mac's Buddy.swift ported piece by piece:
// standing on the window in front and jumping between windows, being picked
// up and thrown, strolls along his edge, headphones while music plays,
// sitting when you're away or it's late, the 25-minute sit with its candle,
// the guided breath, the glow while an agent works, and his helpers.
//
// Hooked into App.cs through TickDesk (every 1/30 s), SecondDesk (once a
// second), AddDeskMenu, ToggleSit and ToggleBreath, plus a few calls from its
// animation, mouse and placement code. Times here are seconds on a monotonic
// clock (DeskNow) unless they say otherwise; positions are physical pixels.

using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Reflection;
using System.Windows.Forms;
using Microsoft.Win32;

namespace Rick
{
    internal sealed partial class Buddy
    {
        // Timing, shrinkable with RUBIN_CTX_FAST=1 like the Mac's test knobs.
        /// Actively at the machine this long, and he suggests stepping away.
        private static double breakEvery = 90 * 60;
        /// Away this long counts as a break taken.
        private static double breakReset = 15 * 60;
        /// Away this long, he sits down and meditates...
        private static double meditateAfter = 8 * 60;
        /// ...and late at night, this long, he nods off.
        private static double sleepAfter = 12 * 60;
        /// A busy pose with no news for this long is a session that died.
        private static double busyStaleAfter = 30 * 60;
        /// An agent on one task this long: he sits and keeps watch.
        private static double longTaskAfter = 10 * 60;
        /// A gap in your activity this long makes the next activity an arrival;
        /// this long, a return.
        private static double arrivalGap = 4 * 60 * 60;
        private static double returnGap = 3 * 24 * 60 * 60;
        private static double sitLength = 25 * 60;
        private static int nightStart = 23;
        private static int nightEnd = 5;
        private static DayOfWeek weekEndDay = DayOfWeek.Friday;
        private static int weekEndHour = 17;

        /// The headphones-on states. Leaving them always goes through "unphones".
        private static readonly string[] MusicStates =
            { "phones", "groove", "charge-phones", "flip-phones", "land-phones", "feel", "fingerup", "sway" };
        /// Poses he jumps from. Anything holding a prop or sitting glides instead.
        private static readonly string[] LeapingPoses =
        {
            "idle", "think", "stroke", "nod", "glance", "adjust", "glint", "land", "touchdown", "groove",
            "land-phones", "feel", "fingerup", "sway", "walk", "grabbed", "held", "wince", "fistpump", "proud",
        };
        private static readonly string[] GrooveMoments = { "feel", "fingerup", "sway" };
        private static readonly string[] BreathTexts = { "In…", "Hold…", "Out…" };
        private static readonly double[] BreathLengths = { 4, 4, 6 };
        private const double BreathLead = 1.6;  // let him get seated first

        private static readonly IntPtr PerchHome = IntPtr.Zero;
        private static readonly IntPtr PerchUnknown = new IntPtr(-1);

        private bool deskStarted;
        private bool firstRun;
        private double deskStartedAt;
        private WindowWatch watch;
        private MusicWatcher music;
        private readonly GlowPainter glowPainter = new GlowPainter();
        private int[] canvas;
        private bool mirrored;
        private bool shownMirrored;
        private int shownGlow;

        // Standing on windows.
        /// The window he's on; PerchHome is his home spot; PerchUnknown means
        /// look again and hop.
        private IntPtr perchedOn = PerchUnknown;
        private PerchLook look;
        private bool perchFrameKnown;
        private Rectangle perchFrame;
        private string perchApp;
        /// How far along a window's top edge he stands: 0 left, 1 right.
        private double perchSpot = 0.85;
        /// Where you've put him inside each app's windows (exe name -> x, y
        /// fractions, y from the bottom). Wins over the top edge.
        private readonly Dictionary<string, double[]> appSpots =
            new Dictionary<string, double[]>(StringComparer.OrdinalIgnoreCase);
        /// A different window came to the front, and when: hops wait a beat for
        /// it to settle, so flicking through Alt-Tab doesn't send him bouncing.
        private bool candidate;
        private IntPtr candidateId;
        private double candidateSince;
        private int ticksSincePerchPoll;
        private bool perchPollNow;
        private bool fullscreenCheckNow;
        /// Poll every tick until then: the window he's on is being moved.
        private double perchFastUntil = -1;
        /// After a landing, a moment to dust himself off before going back.
        private double perchPauseUntil = -1;
        private bool perchBaseKnown;
        private int perchBaseX;
        private int perchBaseBottom;
        private bool homeKnown;
        private int homeX;
        private int homeBottom;
        private int homeWidth;

        // Jumps, throws and strolls.
        private sealed class Hop
        {
            public int FromX, FromBottom, ToX, ToBottom;
            public double Start, Duration, Height;
            public bool Leaps, Charged, Rightward, Phones, Launched;
            public int Spins;
            public string Resume;
        }
        private Hop hop;
        private int chargeTicks = -1;
        private Flight fling;
        private double flingStarted;
        private double flingLast;
        private bool heldWithPhones;
        private sealed class Stroll
        {
            public double Target;
            public bool Returning;
            public double PauseUntil = -1;
        }
        private Stroll stroll;
        private double strollOffset;
        private int strollHomeX;
        private int strollHomeBottom;
        private readonly DragTrail trail = new DragTrail();

        // Music.
        private HashSet<string> musicIgnored;
        /// Headphones on until then whatever's playing (HeadphonesFor).
        private double grooveUntil = -1;
        private double musicStoppedAt = -1e9;
        private double nextMomentAt = double.MaxValue;
        private string lastMoment = "";

        // Agents.
        private bool claudeWorking;
        private double glow;
        private int ticksSinceGlow;
        private string knockedId;
        private double busySince = -1;
        private bool lastRunWasLong;
        private double lastStateEvent;
        /// Why he's seated, when he is: "away" (you left; your return ends it),
        /// "asleep", "night" (morning ends it), "long" (the task's end ends
        /// it); null when you asked for the sit.
        private string sitReason;

        // You.
        private double activeSeconds;
        private double lastPollAt;
        private bool locked;
        private double lockedAt;
        private double lastActiveAt;  // unix seconds
        private int activePollsSinceSave;
        private bool pretendAway;

        // The breath, the sit, quiet.
        private double breathStart;
        private int breathStep;
        private bool hushed;
        private bool asideNow;

        // Companions.
        private Companion candle;
        private Companion helpersWindow;
        private Companion puff;
        private HelpersArt helpersArt;
        private int candleFrame;
        private int candleTicks;
        private int puffFrame;
        private int puffTicks;
        private bool puffing;
        private int helpersPixel;
        private bool helpersGrowLeft;
        private bool helpersDirty = true;

        private static FieldInfo bubbleForm, bubbleLayout, bubblePlacement;
        private static bool bubbleFieldsTried;

        // ------------------------------------------------------------ state

        private double DeskNow { get { return clock.Elapsed.TotalSeconds; } }
        private bool PerchOn { get { return prefs.GetBool("perch", false); } }
        private bool GrooveEnabled { get { return prefs.GetBool("groove", true); } }
        private bool Sitting { get { return sitUntil.HasValue && sitUntil.Value > DateTime.UtcNow; } }
        private bool PerchedOnWindow { get { return PerchOn && perchedOn != PerchHome && perchedOn != PerchUnknown; } }
        private bool MusicHeard { get { return GrooveEnabled && music != null && music.IsPlaying; } }
        private bool HeadphonesHeld { get { return grooveUntil > 0 && DeskNow < grooveUntil; } }
        private bool GrooveWanted { get { return (MusicHeard || HeadphonesHeld) && !Sitting && !breathing; } }
        private static bool IsMusicState(string name) { return Array.IndexOf(MusicStates, name) >= 0; }
        private static bool IsSitting(string name) { return Array.IndexOf(SittingStates, name) >= 0; }

        /// Music changes the meaning of "nothing much is happening": with it
        /// playing, rest is the groove, and so is an agent working or
        /// finishing. An agent needing you still takes the headphones off.
        private string WithMusic(string pose)
        {
            return GrooveWanted && (pose == "idle" || pose == "think" || pose == "stroke" || pose == "nod")
                ? "groove" : pose;
        }

        private void RestoreAgentPose()
        {
            Request(RestingPose());
        }

        /// For anything that takes over the body on purpose: forget the fidget
        /// in flight so its return-to-idle can't yank the new pose away.
        private void CancelFidget()
        {
            fidgetUntil = null;
            ScheduleNextFidget();
        }

        /// Never interject over a sit, a breath, or a fullscreen window.
        private bool DeskCanSpeak()
        {
            return CanSpeakContextual() && !Sitting && !breathing && !asideNow && window.Visible;
        }

        // ------------------------------------------------------------ start

        /// From PlaceAtStart, before the first-run greeting marks him welcomed.
        private void PrepareDesk()
        {
            if (Environment.GetEnvironmentVariable("RUBIN_CTX_FAST") == "1")
            {
                breakEvery = 30;
                breakReset = 10;
                meditateAfter = 15;
                sleepAfter = 25;
                busyStaleAfter = 60;
                arrivalGap = 40;
                returnGap = 90;
                weekEndDay = DateTime.Now.DayOfWeek;
                weekEndHour = 0;
                longTaskAfter = 18;
                sitLength = 12;
            }
            if (Environment.GetEnvironmentVariable("RUBIN_FORCE_NIGHT") == "1")
            {
                nightStart = 0;
                nightEnd = 24;
            }
            firstRun = !prefs.GetBool("welcomed", false);
            // Standing on windows is new. A fresh install starts with it; anyone
            // who already put him somewhere keeps that spot until they choose it.
            if (!prefs.Has("perch")) prefs.Set("perch", firstRun);
            perchSpot = PerchMath.Clamp01(prefs.GetDouble("perchSpot", 0.85));
            foreach (string entry in prefs.GetList("appSpots"))
            {
                string app;
                double sx, sy;
                if (PerchMath.ParseSpot(entry, out app, out sx, out sy)) appSpots[app] = new double[] { sx, sy };
            }
            musicIgnored = new HashSet<string>(prefs.GetList("musicIgnored"), StringComparer.OrdinalIgnoreCase);
            // A sit survives a restart (an update, a crash) until its time is up.
            double until = prefs.GetDouble("sitUntil", 0), unix = UnixNow();
            if (until > unix) sitUntil = DateTime.UtcNow.AddSeconds(until - unix);
            else if (prefs.Has("sitUntil")) prefs.Remove("sitUntil");
            lastActiveAt = prefs.GetDouble("lastActive", 0);
        }

        /// The first tick: hooks, the music watcher, a sit to resume.
        private void StartDesk()
        {
            deskStarted = true;
            double now = DeskNow;
            deskStartedAt = now;
            lastPollAt = now;
            lastStateEvent = now;
            try
            {
                watch = new WindowWatch();
                watch.Start();
            }
            catch (Exception e)
            {
                Log.Write("window watch: " + e.Message);
            }
            music = new MusicWatcher();
            music.OnChange = MusicChanged;
            helpersArt = new HelpersArt(sprites);
            try
            {
                SystemEvents.SessionSwitch += OnSessionSwitch;
            }
            catch (Exception e)
            {
                Log.Verbose("session switch: " + e.Message);
            }
            if (Sitting)
            {
                UpdateHush();
                Request("meditate");
                ShowCandle();
            }
        }

        private void OnSessionSwitch(object sender, SessionSwitchEventArgs e)
        {
            SessionSwitchReason reason = e.Reason;
            try
            {
                window.BeginInvoke(new MethodInvoker(delegate
                {
                    if (reason == SessionSwitchReason.SessionLock || reason == SessionSwitchReason.ConsoleDisconnect
                        || reason == SessionSwitchReason.RemoteDisconnect)
                    {
                        if (!locked) lockedAt = DeskNow;
                        locked = true;
                    }
                    else if (reason == SessionSwitchReason.SessionUnlock || reason == SessionSwitchReason.ConsoleConnect
                        || reason == SessionSwitchReason.RemoteConnect)
                    {
                        locked = false;
                    }
                    Log.Verbose("session " + reason);
                }));
            }
            catch (Exception) { }
        }

        // -------------------------------------------------------- the clock

        partial void TickDesk()
        {
            if (!deskStarted) StartDesk();
            double now = DeskNow;
            if (watch != null)
            {
                if (watch.ForegroundChanged)
                {
                    watch.ForegroundChanged = false;
                    perchPollNow = true;
                    fullscreenCheckNow = true;
                }
                if (watch.FollowedMoved)
                {
                    watch.FollowedMoved = false;
                    perchFastUntil = now + 0.6;
                    perchPollNow = true;
                }
            }
            if (fullscreenCheckNow)
            {
                fullscreenCheckNow = false;
                CheckFullscreen();
            }

            // Standing on windows: a look at the front window twice a second,
            // at once when it changes, five times a second while a new one
            // settles, and every tick while one is moving or a button is down.
            ticksSincePerchPoll++;
            if (PerchOn)
            {
                bool following = now < perchFastUntil || DeskNative.LeftButtonDown();
                int every = following ? 1 : candidate ? 6 : 15;
                if (perchPollNow || ticksSincePerchPoll >= every)
                {
                    ticksSincePerchPoll = 0;
                    perchPollNow = false;
                    UpdatePerch(now);
                }
            }
            StepHop(now);
            StepStroll(now);
            StepFling(now);
            StepGlow(now);
            StepCandle();
            StepHelpers();
            StepPuff();
            StepMoments(now);
            StepBreath(now);
            if (asideNow && bubble.IsVisible) bubble.Hide();
        }

        partial void SecondDesk()
        {
            if (!deskStarted) return;
            double now = DeskNow;
            long seconds = tickCount / TicksPerSecond;
            claudeWorking = false;
            double unix = UnixNow();
            foreach (Session s in sessions)
            {
                if (s.EffectivePhase(unix) == "working") claudeWorking = true;
            }
            CheckFullscreen();
            if (sitUntil.HasValue && sitUntil.Value <= DateTime.UtcNow) FinishSit(true);
            PollPresence(now);
            if (music != null) music.Poll(now, musicIgnored);
            if (grooveUntil > 0 && now >= grooveUntil)
            {
                grooveUntil = -1;  // the while is up
                if (!MusicHeard && (IsMusicState(current) || pendingTarget == "groove")) RestoreAgentPose();
            }
            UpdateHelpers();
            if (seconds % 5 == 0) KeepCompanionsBelow();
            UpdateHush();
            if (Log.Debug) DeskCommands();
        }

        // ------------------------------------------------- standing on windows

        private void UpdatePerch(double now)
        {
            if (!window.Visible || asideNow || pressed || dragging || hop != null || fling != null
                || now < perchPauseUntil || watch == null)
                return;
            watch.Look(ref look);
            IntPtr id;
            int spotX, spotBottom;
            switch (look.Kind)
            {
                case WindowWatch.None:
                    id = PerchHome;
                    HomeSpot(out spotX, out spotBottom);
                    perchFrameKnown = false;
                    perchApp = null;
                    break;
                case WindowWatch.Window:
                    double[] appSpot;
                    appSpots.TryGetValue(look.App, out appSpot);
                    if (!PerchMath.Origin(look.Frame, look.Area, look.TopOnScreen, width, height,
                            sprites.Baseline * pixel, dpi / 96.0, perchSpot, appSpot, out spotX, out spotBottom))
                        return;
                    id = look.Hwnd;
                    perchFrame = look.Frame;
                    perchFrameKnown = true;
                    perchApp = look.App;
                    break;
                default:
                    return;  // keep: his own menu in front, the taskbar, a switcher
            }

            perchBaseKnown = true;
            perchBaseX = spotX;
            perchBaseBottom = spotBottom;
            if (id == perchedOn)
            {
                candidate = false;
                // Same window, moved or resized under him: ride along, no jump,
                // a stroll in progress included.
                int hereX = PerchMath.Round(spotX + strollOffset);
                if (x != hereX || bottom != spotBottom)
                {
                    perchFastUntil = now + 0.6;
                    Move(hereX, spotBottom);
                }
                return;
            }
            // A different window. Give it a beat to settle before jumping.
            if (!candidate || candidateId != id)
            {
                candidate = true;
                candidateId = id;
                candidateSince = now;
                return;
            }
            if (now - candidateSince < 0.25) return;
            candidate = false;
            SetPerchedOn(id);
            Log.Verbose("perch: " + (id == PerchHome ? "home" : look.App) + " at " + spotX + "," + spotBottom);
            EndStroll();
            Jump(spotX, spotBottom);
        }

        private void SetPerchedOn(IntPtr id)
        {
            perchedOn = id;
            if (watch != null) watch.Follow(id == PerchHome || id == PerchUnknown ? IntPtr.Zero : id);
        }

        /// Where he lives when there's no window to stand on: the spot you
        /// last left him on the desktop, or bottom-right above the taskbar.
        private void HomeSpot(out int hx, out int hb)
        {
            if (homeKnown && homeWidth == width)
            {
                hx = homeX;
                hb = homeBottom;
                return;
            }
            double sx = prefs.GetDouble("x", double.NaN), sb = prefs.GetDouble("bottom", double.NaN);
            if (!double.IsNaN(sx) && !double.IsNaN(sb) && OnAMonitor(new Rectangle((int)sx, (int)sb - height, width, height)))
            {
                hx = (int)sx;
                hb = (int)sb;
            }
            else
            {
                Rectangle area = Screen.PrimaryScreen.WorkingArea;
                int margin = Margin(dpi);
                hx = area.Right - width - margin;
                hb = area.Bottom - margin;
            }
            homeKnown = true;
            homeX = hx;
            homeBottom = hb;
            homeWidth = width;
        }

        private static bool OnAMonitor(Rectangle rect)
        {
            DeskNative.RECT r = new DeskNative.RECT();
            r.Left = rect.Left;
            r.Top = rect.Top;
            r.Right = rect.Right;
            r.Bottom = rect.Bottom;
            return DeskNative.MonitorFromRect(ref r, DeskNative.MONITOR_DEFAULTTONULL) != IntPtr.Zero;
        }

        /// His spot on the desktop is wherever he is now.
        private void SaveHome()
        {
            prefs.Set("x", (double)x);
            prefs.Set("bottom", (double)bottom);
            homeKnown = false;
        }

        private void SaveAppSpots()
        {
            List<string> list = new List<string>();
            foreach (KeyValuePair<string, double[]> pair in appSpots)
                list.Add(PerchMath.FormatSpot(pair.Key, pair.Value[0], pair.Value[1]));
            prefs.Set("appSpots", list);
        }

        /// Let go after a drag. Standing on windows: dropped on the front
        /// window's top edge, that's how far along it he stands; dropped inside
        /// it, that spot is his in that app. Otherwise, his spot on the desktop.
        private void DeskDropped()
        {
            homeKnown = false;
            if (!PerchOn || perchedOn == PerchHome || !perchFrameKnown || perchApp == null)
            {
                SaveHome();
                return;
            }
            double spot, sx, sy;
            int kind = PerchMath.Drop(perchFrame, x, bottom, width, height, sprites.Baseline * pixel, dpi / 96.0,
                out spot, out sx, out sy);
            if (kind == PerchMath.DropOnEdge)
            {
                if (!double.IsNaN(spot))
                {
                    perchSpot = spot;
                    prefs.Set("perchSpot", spot);
                }
                appSpots.Remove(perchApp);
            }
            else if (kind == PerchMath.DropInside)
            {
                appSpots[perchApp] = new double[] { sx, sy };
            }
            SaveAppSpots();
            perchedOn = PerchUnknown;  // look again, and go to it
            Log.Verbose("dropped: " + (kind == PerchMath.DropOnEdge ? "on the edge" : kind == PerchMath.DropInside
                ? "inside " + perchApp : "elsewhere"));
        }

        private void TogglePerch()
        {
            prefs.Set("perch", !PerchOn);
            candidate = false;
            SetPerchedOn(PerchUnknown);
            if (!PerchOn)
            {
                int hx, hb;
                homeKnown = false;
                HomeSpot(out hx, out hb);
                EndStroll();
                Jump(hx, hb);
            }
        }

        /// A fullscreen window in front on his monitor (a game, a slideshow, a
        /// film): he steps out of the way until it isn't.
        private void CheckFullscreen()
        {
            if (watch == null || pressed || dragging) return;
            Rectangle monitor;
            bool aside = false;
            if (watch.ForegroundFullscreen(out monitor))
                aside = monitor.Contains(x + width / 2, bottom - height / 2);
            StandAside(aside);
        }

        private void StandAside(bool aside)
        {
            if (aside == asideNow) return;
            asideNow = aside;
            Log.Verbose(aside ? "aside: a fullscreen window is in front" : "aside: over");
            if (aside)
            {
                bubble.Hide();
                window.Hide();
                if (candle != null) candle.Hide();
                if (helpersWindow != null) helpersWindow.Hide();
                if (puff != null) puff.Hide();
            }
            else
            {
                window.Show();
                window.KeepOnTop();
                if (Sitting) ShowCandle();
                helpersDirty = true;
                UpdateHelpers();
            }
            UpdateHush();
        }

        // ----------------------------------------------------- moving him

        /// Everything that moves him goes through here, so what travels with
        /// him (the candle, his helpers, a bubble) comes along.
        private void Move(int nx, int nb)
        {
            if (nx == x && nb == bottom) return;
            x = nx;
            bottom = nb;
            if (window.IsHandleCreated) window.MoveTo(x, bottom - height);
            PlaceCompanions();
            FollowBubble();
        }

        /// A ballistic arc from here to there. A real jump charges up first
        /// and spins in the air; a short one just hops; seated, holding a prop
        /// or mid-gesture, he glides the same arc in whatever he's doing.
        private void Jump(int toX, int toBottom)
        {
            double dx = toX - x, dy = toBottom - bottom;
            double distance = Math.Sqrt(dx * dx + dy * dy);
            double scale = dpi / 96.0;
            if (distance < HopPlan.NudgeUnder * scale || !window.Visible || reduceMotion)
            {
                hop = null;
                Move(toX, toBottom);
                return;
            }
            bool phones = IsMusicState(current);
            bool leaping = Array.IndexOf(LeapingPoses, current) >= 0 && !breathing && !Sitting;
            HopPlan plan = HopPlan.Make(distance, scale, leaping, phones, ChargeTicks());
            Log.Verbose((plan.Charged ? "jump" : plan.Leaps ? "hop" : "glide") + " to " + toX + "," + toBottom
                + " [" + current + "]");
            Hop next = new Hop();
            next.FromX = x;
            next.FromBottom = bottom;
            next.ToX = toX;
            next.ToBottom = toBottom;
            next.Start = DeskNow + plan.WindUp;
            next.Duration = plan.Duration;
            next.Height = plan.Height;
            next.Leaps = plan.Leaps;
            next.Charged = plan.Charged;
            next.Spins = plan.Spins;
            next.Rightward = toX >= x;
            next.Phones = phones;
            next.Resume = plan.Leaps && CurrentAnimation.Next == null && current != "idle" ? current : null;
            hop = next;
            if (plan.Leaps)
            {
                // Straight into the jump: nothing should bridge into it.
                // Anything already queued waits for the landing.
                afterDrag = pendingTarget;
                pendingTarget = null;
                Play(plan.Charged ? (phones ? "charge-phones" : "charge") : "leap");
            }
        }

        /// The charge runs to its glint; its last frame is held until liftoff.
        private int ChargeTicks()
        {
            if (chargeTicks >= 0) return chargeTicks;
            Animation charge;
            int ticks = 0;
            if (sprites.Animations.TryGetValue("charge", out charge))
            {
                for (int i = 0; i < charge.Frames.Count - 1; i++) ticks += charge.Frames[i].Hold;
            }
            chargeTicks = ticks + 2;
            return chargeTicks;
        }

        private void StepHop(double now)
        {
            Hop jump = hop;
            if (jump == null) return;
            double t = (now - jump.Start) / jump.Duration;
            if (t < 0) return;  // still winding up
            if (!jump.Launched)
            {
                jump.Launched = true;
                if (jump.Charged) LeaveBurst();
            }
            if (t >= 1)
            {
                hop = null;
                Move(jump.ToX, jump.ToBottom);
                string next = afterDrag ?? jump.Resume;
                afterDrag = null;
                if (jump.Leaps)
                {
                    Play(jump.Charged ? (jump.Phones ? "land-phones" : "land") : "touchdown");
                    pendingTarget = next;  // the landing first, then this
                }
                else if (next != null)
                {
                    Request(next);
                }
                Rescale();
                return;
            }
            if (jump.Charged)
                ShowFrame(jump.Phones ? "flip-phones" : "flip", HopPlan.FlipFrame(t, jump.Spins, jump.Rightward));
            int hx, hb;
            HopPlan.At(t, jump.FromX, jump.FromBottom, jump.ToX, jump.ToBottom, jump.Height, out hx, out hb);
            Move(hx, hb);
        }

        /// Picked up mid-jump: drop the jump where he is, back on his feet.
        private void CancelHop()
        {
            Hop jump = hop;
            if (jump == null) return;
            hop = null;
            string next = afterDrag ?? jump.Resume;
            afterDrag = null;
            if (jump.Leaps) Request(WithMusic(next ?? "idle"));
        }

        /// Hold one frame, for motion driven from here (the tuck in the air).
        private void ShowFrame(string name, int frame)
        {
            Animation animation;
            if (!sprites.Animations.TryGetValue(name, out animation) || frame < 0 || frame >= animation.Frames.Count) return;
            if (current == name && frameIndex == frame) return;
            current = name;
            frameIndex = frame;
            ticksOnFrame = 0;
            Render(false);
        }

        // ------------------------------------------------- picked up, thrown

        /// The press that may become a drag: catch him mid-air, and start the
        /// trail a throw's speed is measured from.
        private void DeskGrab(Point cursor)
        {
            CancelHop();
            if (fling != null)
            {
                fling = null;
                string next = afterDrag ?? RestingPose();
                afterDrag = null;
                Request(next);
            }
            trail.Clear();
            NoteTrail(cursor);
        }

        private void NoteTrail(Point cursor)
        {
            trail.Add(DeskNow, cursor.X, cursor.Y);
        }

        /// Speed over the last tenth of a second, in pixels per second.
        private bool ReleaseVelocity(out double vx, out double vy)
        {
            bool moving = trail.Velocity(DeskNow, out vx, out vy);
            Log.Verbose("let go at " + (int)vx + "," + (int)vy + (moving ? " px/s" : ", stopped"));
            return moving;
        }

        /// Let go mid-swing: he flies, tumbling, under gravity, off the sides
        /// of the screen, until he comes down on the window he lives on or the
        /// bottom of the screen.
        private void ThrowHim(double vx, double vy)
        {
            EndStroll();
            CancelHop();
            fling = new Flight(x, bottom, vx, vy, dpi / 96.0, heldWithPhones || IsMusicState(current));
            flingStarted = flingLast = DeskNow;
            Log.Verbose("thrown " + (int)vx + "," + (int)vy);
        }

        private void StepFling(double now)
        {
            Flight flight = fling;
            if (flight == null) return;
            double dt = now - flingLast;
            flingLast = now;
            Rectangle work, monitor;
            DeskNative.MonitorAt(new Rectangle((int)flight.X, (int)flight.Bottom - height, width, height), out work, out monitor);
            bool hasFrame = PerchOn && perchFrameKnown;
            flight.Step(dt, now - flingStarted, work, width, height, sprites.Baseline * pixel, dpi / 96.0, pixel,
                perchFrame, hasFrame);
            if (flight.Landed)
            {
                fling = null;
                Move(PerchMath.Round(flight.X), PerchMath.Round(flight.Bottom));
                LandedFromThrow(flight.OnWindowTop, flight.Phones);
                return;
            }
            ShowFrame(flight.Phones ? "flip-phones" : "flip", flight.Frame(now - flingStarted));
            Move(PerchMath.Round(flight.X), PerchMath.Round(flight.Bottom));
        }

        private void LandedFromThrow(bool onWindowTop, bool phones)
        {
            Play(phones ? "land-phones" : "land");
            pendingTarget = afterDrag ?? RestingPose();
            afterDrag = null;
            perchPauseUntil = DeskNow + 1.4;  // dust himself off first
            Rescale();
            Log.Verbose("landed" + (onWindowTop ? " on the window" : ""));
            if (!PerchOn)
            {
                SaveHome();
                return;
            }
            if (onWindowTop && perchFrameKnown)
            {
                // Landed on his window's top edge: that's where he stands now.
                perchSpot = PerchMath.SpotOnEdge(perchFrame, x, width, dpi / 96.0, perchSpot);
                prefs.Set("perchSpot", perchSpot);
                if (perchApp != null && appSpots.Remove(perchApp)) SaveAppSpots();
            }
            perchedOn = PerchUnknown;  // look again, and jump back to his spot if this isn't it
        }

        // ----------------------------------------------------------- strolls

        /// Where his spot is, for a stroll to start from and come back to.
        private void StrollBase(out int bx, out int bb)
        {
            if (PerchOn && perchBaseKnown)
            {
                bx = perchBaseX;
                bb = perchBaseBottom;
            }
            else
            {
                bx = strollHomeX;
                bb = strollHomeBottom;
            }
        }

        /// Off along the edge he's standing on, 40-120 DIPs, toward the side
        /// with room. False if there's nowhere to go.
        private bool StartStroll()
        {
            if (stroll != null || hop != null || fling != null || pressed || dragging || !window.Visible || asideNow
                || Sitting || breathing || reduceMotion)
                return false;
            strollHomeX = x;
            strollHomeBottom = bottom;
            int bx, bb;
            StrollBase(out bx, out bb);
            double scale = dpi / 96.0;
            int below = sprites.Baseline * pixel;
            Rectangle work, monitor;
            DeskNative.MonitorAt(new Rectangle(bx, bb - height, width, height), out work, out monitor);
            int low, high;
            if (PerchOn && perchedOn != PerchHome && perchFrameKnown)
            {
                if (Math.Abs(bb - (perchFrame.Top + below)) < 1)
                {
                    int corner = PerchMath.Round(PerchMath.CornerDips * scale);
                    low = perchFrame.Left + corner;  // on its top edge
                    high = perchFrame.Right - corner - width;
                }
                else
                {
                    Rectangle inside = PerchMath.InsideRange(perchFrame, width, height, scale);
                    low = inside.Left;
                    high = inside.Right;
                }
            }
            else
            {
                low = work.Left + PerchMath.Round(8 * scale);
                high = work.Right - PerchMath.Round(8 * scale) - width;
            }
            low = Math.Max(low, work.Left);
            high = Math.Min(high, work.Right - width);
            double distance = (40 + random.NextDouble() * 80) * scale;
            bool left = bx - low >= distance, right = high - bx >= distance;
            bool goRight;
            if (left && right) goRight = random.Next(2) == 0;
            else if (right) goRight = true;
            else if (left) goRight = false;
            else return false;
            CancelFidget();
            stroll = new Stroll();
            stroll.Target = goRight ? distance : -distance;
            mirrored = !goRight;
            Play("walk");
            Log.Verbose("stroll " + (goRight ? "right " : "left ") + (int)distance);
            return true;
        }

        /// A walking pace, ten sprite pixels a second: out, a look around, and back.
        private void StepStroll(double now)
        {
            Stroll walk = stroll;
            if (walk == null) return;
            if (walk.PauseUntil >= 0)
            {
                if (now < walk.PauseUntil) return;
                walk.PauseUntil = -1;
                walk.Returning = true;
                walk.Target = 0;
                mirrored = strollOffset > 0;
                Play("walk");
                return;
            }
            double step = 10.0 * pixel / TicksPerSecond;
            double remaining = walk.Target - strollOffset;
            if (Math.Abs(remaining) <= step)
            {
                strollOffset = walk.Target;
                if (walk.Returning)
                {
                    EndStroll();
                    Request(RestingPose());
                    ScheduleNextFidget();
                }
                else
                {
                    walk.PauseUntil = now + 1.4 + random.NextDouble() * 1.2;
                    mirrored = false;
                    Play("glance");
                }
            }
            else
            {
                strollOffset += remaining > 0 ? step : -step;
            }
            int bx, bb;
            StrollBase(out bx, out bb);
            Move(PerchMath.Round(bx + strollOffset), bb);
        }

        private void EndStroll()
        {
            if (stroll == null) return;
            stroll = null;
            strollOffset = 0;
            if (mirrored)
            {
                mirrored = false;
                Render(false);
            }
        }

        // ------------------------------------------------------------- music

        private void MusicChanged(bool playing)
        {
            Log.Verbose("music " + (playing ? "playing: " + string.Join(", ", music.HeardApps.ToArray()) : "stopped"));
            double now = DeskNow;
            if (!playing)
            {
                musicStoppedAt = now;
                if (HeadphonesHeld) return;  // asked to keep them on a while yet
                if (afterDrag == "groove") afterDrag = null;  // started and stopped mid-jump
                if (IsMusicState(current) || pendingTarget == "groove") RestoreAgentPose();
                return;
            }
            if (!GrooveEnabled || !StartGroove()) return;
            // Music back after a long silence: sometimes, a word about listening.
            if (now - musicStoppedAt >= 30 * 60 && random.Next(2) == 0)
            {
                After(1.5, delegate
                {
                    if (DeskCanSpeak()) SpeakContextual("listening");
                });
            }
        }

        /// Headphones on, unless a sit, a breath or an agent needing you
        /// comes first (the groove starts once you've answered).
        private bool StartGroove()
        {
            if (Sitting || breathing) return false;
            if (current == "glasses" || current == "look" || current == "knock") return false;
            CancelFidget();
            sitReason = null;
            Request("groove");
            return true;
        }

        // ------------------------------------------ for other features to call

        /// Headphones on for a while whatever's playing (a Studio hour, say):
        /// he grooves as if music were on until then, then goes back to
        /// whatever he'd be doing. Zero or less takes them off now.
        private void HeadphonesFor(double seconds)
        {
            if (seconds > 0)
            {
                grooveUntil = DeskNow + seconds;
                StartGroove();
                return;
            }
            grooveUntil = -1;
            if (!MusicHeard && (IsMusicState(current) || pendingTarget == "groove")) RestoreAgentPose();
        }

        /// A moment's reaction from outside the agent hooks ("fistpump" for a
        /// thing finished, "nod", "proud", "wave"). Played only when he's free
        /// to: not sitting or seated, mid-breath, in the air, held, keeping
        /// still, or out of the way of a fullscreen window. False if not.
        private bool React(string pose)
        {
            if (!sprites.Animations.ContainsKey(pose) || Sitting || breathing || IsSitting(current) || pressed
                || dragging || hop != null || fling != null || reduceMotion || asideNow)
                return false;
            if (pose == "nod" && IsMusicState(current)) return false;  // with the headphones on he's already nodding
            CancelFidget();
            Request(pose);
            return true;
        }

        private void ToggleGroove()
        {
            prefs.Set("groove", !GrooveEnabled);
            if (GrooveEnabled) MusicChanged(music != null && music.IsPlaying);
            else if (IsMusicState(current)) RestoreAgentPose();
        }

        /// Untick an app that keeps a sound channel open and isn't music.
        private void ToggleMusicSource(string exe)
        {
            if (!musicIgnored.Remove(exe)) musicIgnored.Add(exe);
            List<string> list = new List<string>(musicIgnored);
            list.Sort(StringComparer.OrdinalIgnoreCase);
            prefs.Set("musicIgnored", list);
            if (music != null) music.Reconsider(musicIgnored);
        }

        /// Moments in the groove, every minute or so: a cup pressed to the
        /// ear, a finger up, a sway.
        private void StepMoments(double now)
        {
            if (current != "groove" && !IsMusicState(current))
            {
                nextMomentAt = double.MaxValue;
                return;
            }
            if (nextMomentAt == double.MaxValue) nextMomentAt = now + 25 + random.NextDouble() * 25;
            if (current != "groove" || now < nextMomentAt || reduceMotion) return;
            string pick = GrooveMoments[random.Next(GrooveMoments.Length)];
            if (pick == lastMoment) pick = GrooveMoments[(Array.IndexOf(GrooveMoments, pick) + 1 + random.Next(2)) % 3];
            lastMoment = pick;
            nextMomentAt = now + 45 + random.NextDouble() * 55;
            Request(pick);
        }

        // ------------------------------------------------------------ agents

        /// The pose a session change asks for, after the desk has its say:
        /// a knock for a new permission request, proud for the end of a long
        /// run, the groove while music plays, nothing at all during a sit, a
        /// breath, or a long-task sit's more-of-the-same. Null: leave him be.
        private string DeskPose(Session top, string pose)
        {
            if (top == null)
            {
                busySince = -1;
                knockedId = null;
            }
            else if (pose == "glasses" && top.Detail == "Permission requested")
            {
                // A knock on the glass, once per request.
                if (knockedId != top.Id)
                {
                    knockedId = top.Id;
                    if (!pressed && !dragging && hop == null && fling == null && !reduceMotion
                        && sprites.Animations.ContainsKey("knock"))
                        pose = "knock";
                }
            }
            else
            {
                knockedId = null;
            }
            if (Sitting || breathing) return null;
            // Seated for a long run: more of the same work is no reason to stand.
            if (sitReason == "long" && (pose == "think" || pose == "stroke")) return null;
            if (pose == "nod" && lastRunWasLong && sprites.Animations.ContainsKey("proud")) pose = "proud";
            return WithMusic(pose);
        }

        /// How long one unbroken run of work has gone on; from NoteStateEvent.
        /// True when a long run just finished.
        private bool NoteBusy(string pose)
        {
            double now = DeskNow;
            lastStateEvent = now;
            bool longRun = busySince >= 0 && now - busySince >= longTaskAfter;
            if (pose == "think" || pose == "stroke")
            {
                if (busySince < 0) busySince = now;
            }
            else if (pose == "nod" || pose == "idle")
            {
                busySince = -1;
            }
            if (pose == "nod") lastRunWasLong = longRun;
            return pose == "nod" && longRun;
        }

        /// While an agent works he glows, breathing in and out: through the
        /// groove too, so the music never hides that work is happening.
        private void StepGlow(double now)
        {
            if (++ticksSinceGlow < 3) return;
            ticksSinceGlow = 0;
            double target = 0;
            if (claudeWorking && window.Visible)
                target = reduceMotion ? 0.5 : 0.42 + 0.22 * Math.Sin(now * 2 * Math.PI / 2.6);
            if (Math.Abs(target - glow) <= 0.01) return;
            glow = target;
            Render(false);
        }

        private int GlowStep { get { return (int)Math.Round(glow * 100); } }

        // ---------------------------------------------------------- you

        private double SecondsAway(double now)
        {
            if (pretendAway) return 1e6;
            double idle = Native.SecondsIdle();
            if (locked) idle = Math.Max(idle, now - lockedAt);
            return idle;
        }

        private static bool IsNight(DateTime local)
        {
            return PresenceRules.IsNight(local.Hour, nightStart, nightEnd);
        }

        private void PollPresence(double now)
        {
            if (Sitting) return;
            // The machine sleeping is a break, but the idle clock can't see it.
            if (now - lastPollAt >= breakReset) activeSeconds = 0;
            lastPollAt = now;
            double idle = SecondsAway(now);
            DateTime local = DateTime.Now;
            double unix = UnixNow();
            bool night = IsNight(local);

            if (idle < 60)
            {
                activeSeconds += 1;
                // Back from being away: he just gets up. Only for away-sits;
                // a night sit is him sitting WITH you.
                if (sitReason == "away" && IsSitting(current) && !breathing)
                {
                    sitReason = null;
                    Request("idle");
                }
                // Asleep: you're back, so he wakes: up, and a long stretch.
                if (sitReason == "asleep" && current == "sleep")
                {
                    sitReason = null;
                    Request("stretch");
                }
                // An arrival is activity after a real gap, not the date
                // flipping at midnight under your hands.
                bool settled = !firstRun || now - deskStartedAt >= 25;
                if (settled && (lastActiveAt <= 0 || unix - lastActiveAt >= arrivalGap))
                    GreetTheMorning(lastActiveAt > 0 ? unix - lastActiveAt : 0);
                if (settled) lastActiveAt = unix;
                if (++activePollsSinceSave >= 60)
                {
                    activePollsSinceSave = 0;
                    prefs.Set("lastActive", unix);
                }
                GreetTheWeekEnd(local);
                // The break nudge belongs here, while you're present.
                if (activeSeconds >= breakEvery && DeskCanSpeak())
                {
                    SpeakContextual("the world");
                    activeSeconds = 0;
                }
            }
            else
            {
                if (idle >= breakReset) activeSeconds = 0;  // a real break; the clock restarts
                // Nobody's here. He has his own practice.
                if (idle >= meditateAfter && current == "idle")
                {
                    sitReason = "away";
                    Request("meditate");
                }
                // Late, and nobody's been here a while: he nods off where he sits.
                if (night && idle >= sleepAfter
                    && (current == "idle" || (current == "meditate" && (sitReason == "away" || sitReason == "night"))))
                {
                    sitReason = "asleep";
                    Request("sleep");
                }
            }

            // Late: idle becomes the seated pose. He sits with you, not at you.
            if (night && current == "idle" && !fidgetUntil.HasValue && !breathing && pendingTarget == null)
            {
                sitReason = "night";
                Request("meditate");
            }
            else if (!night && (sitReason == "night" || sitReason == "asleep") && IsSitting(current) && !breathing)
            {
                sitReason = null;
                Request("idle");  // morning: back on his feet
            }

            // An agent at ONE task a long time: he sits down and keeps watch.
            if (busySince >= 0 && (current == "think" || current == "stroke") && now - busySince >= longTaskAfter)
            {
                sitReason = "long";
                Request("meditate");
            }

            // A busy pose with no news this long is a session that died
            // without a Stop: no vigil for a ghost.
            if (now - lastStateEvent >= busyStaleAfter)
            {
                if (current == "think" || current == "stroke")
                {
                    busySince = -1;
                    Request("idle");
                }
                else if (sitReason == "long")
                {
                    busySince = -1;
                    sitReason = null;
                    Request("idle");
                }
            }
        }

        /// One line for your first arrival of the day, or after days away, a
        /// return. The day is only marked once he says it.
        private void GreetTheMorning(double gap)
        {
            string day = PresenceRules.DayKey(DateTime.Now);
            if (prefs.GetString("greetDay", null) == day || !DeskCanSpeak()) return;
            prefs.Set("greetDay", day);
            if (gap >= returnGap) SpeakContextual("return");
            else SpeakContextual("beginnings and endings", "practice");
        }

        /// Late on a Friday, the first moment he's idle and you're there: one
        /// line about the week being over. Once a week.
        private void GreetTheWeekEnd(DateTime local)
        {
            if (local.DayOfWeek != weekEndDay || local.Hour < weekEndHour || current != "idle" || pendingTarget != null)
                return;
            string week = PresenceRules.WeekKey(local);
            if (prefs.GetString("weekEnd", null) == week || !DeskCanSpeak()) return;
            prefs.Set("weekEnd", week);
            SpeakContextual("week's end");
        }

        // --------------------------------------------- sit with me, a breath

        partial void ToggleSit()
        {
            if (sitUntil.HasValue)
            {
                FinishSit(false);
                return;
            }
            CancelBreath(false);
            CancelFidget();
            EndStroll();
            sitUntil = DateTime.UtcNow.AddSeconds(sitLength);
            prefs.Set("sitUntil", UnixNow() + sitLength);
            UpdateHush();
            window.KeepOnTop();
            Request("meditate");
            ShowCandle();
            Say("Just this one thing. I’ll sit with you.", 0);
        }

        private void FinishSit(bool announce)
        {
            if (!sitUntil.HasValue) return;
            sitUntil = null;
            prefs.Remove("sitUntil");
            HideCandle();
            RestoreAgentPose();
            UpdateHush();
            ScheduleNextLine();
            ScheduleNextFidget();
            if (announce && window.Visible && !asideNow && !InQuietHour)
                Say("That was a little space for the work. Take a breath.", 0);
        }

        /// A slow minute together: he sits, and the bubble paces four rounds
        /// of 4-4-6. No streaks, no history, no reminder to do it again.
        partial void ToggleBreath()
        {
            if (breathing)
            {
                CancelBreath(true);
                return;
            }
            FinishSit(false);
            CancelFidget();
            EndStroll();
            window.KeepOnTop();
            Request("meditate");
            breathing = true;
            breathStart = DeskNow;
            breathStep = 0;
            UpdateHush();
        }

        private void StepBreath(double now)
        {
            if (!breathing) return;
            while (breathStep < 12)
            {
                int kind = breathStep % 3;
                double due = breathStart + BreathLead + (breathStep / 3) * 14 + (kind == 0 ? 0 : kind == 1 ? 4 : 8);
                if (now < due) return;
                Say(BreathTexts[kind], BreathLengths[kind] - 0.4);
                Log.Verbose("breath " + (breathStep + 1) + ": " + BreathTexts[kind]);
                breathStep++;
            }
            if (now < breathStart + BreathLead + 56 + 0.5) return;
            breathing = false;
            UpdateHush();
            RestoreAgentPose();  // back to the current session, without chatter
        }

        private void CancelBreath(bool standUp)
        {
            if (!breathing) return;
            breathing = false;
            bubble.Hide();
            UpdateHush();
            if (standUp) RestoreAgentPose();
        }

        /// Chatter stays quiet during a sit, a breath, or a fullscreen window.
        private void UpdateHush()
        {
            bool want = Sitting || breathing || asideNow;
            if (want) nextLineAt = DateTime.MaxValue;
            if (want == hushed) return;
            hushed = want;
            if (!want) ScheduleNextLine();
        }

        // ------------------------------------------------------- companions

        private void ShowCandle()
        {
            Animation art;
            if (!sprites.Animations.TryGetValue("candle", out art) || art.Frames.Count == 0) return;
            if (candle == null) candle = new Companion();
            candleFrame = 0;
            candleTicks = 0;
            RenderCandle();
            if (!asideNow) candle.Show(window.Handle);
        }

        private void HideCandle()
        {
            if (candle != null) candle.Hide();
        }

        /// Just to his right, on the same ground.
        private void RenderCandle()
        {
            Animation art;
            if (candle == null || !sprites.Animations.TryGetValue("candle", out art) || art.Frames.Count == 0) return;
            int w, h;
            candle.Buffer = Painter.Render(sprites, art.Frames[candleFrame % art.Frames.Count].Pixels, pixel, false,
                candle.Buffer, out w, out h);
            candle.Present(candle.Buffer, w, h, x + 14 * pixel, bottom - h);
        }

        private void StepCandle()
        {
            if (candle == null || !candle.Shown || reduceMotion) return;
            Animation art;
            if (!sprites.Animations.TryGetValue("candle", out art) || art.Frames.Count == 0) return;
            if (++candleTicks < Math.Max(1, art.Frames[candleFrame % art.Frames.Count].Hold)) return;
            candleTicks = 0;
            candleFrame = (candleFrame + 1) % art.Frames.Count;
            RenderCandle();
        }

        /// One little helper per running subagent, beside him.
        private void UpdateHelpers()
        {
            if (helpersArt == null || !helpersArt.HasArt) return;
            int count = window.Visible && !asideNow ? helpers : 0;
            if (count == 0)
            {
                if (helpersWindow != null) helpersWindow.Hide();
                helpersArt.SetCount(0);
                return;
            }
            if (helpersWindow == null) helpersWindow = new Companion();
            if (count != helpersArt.Count || helpersPixel != pixel)
            {
                helpersArt.SetCount(count);
                helpersDirty = true;
            }
            PlaceHelpers();
            helpersWindow.Show(window.Handle);
        }

        /// Beside him on the same ground: to his left, or his right when the
        /// screen's edge is too close.
        private void PlaceHelpers()
        {
            if (helpersWindow == null || helpersArt == null || helpersArt.Count == 0) return;
            int needed = helpersArt.NeededWidth(pixel);
            Rectangle work, monitor;
            DeskNative.MonitorAt(new Rectangle(x, bottom - height, width, height), out work, out monitor);
            // His canvas has a couple of empty pixels either side.
            int left = x + 2 * pixel - needed;
            bool growsLeft = left >= work.Left || x + width + needed > work.Right;
            int hx = growsLeft ? left : x + width - 2 * pixel;
            if (helpersDirty || growsLeft != helpersGrowLeft || helpersPixel != pixel)
            {
                helpersGrowLeft = growsLeft;
                RenderHelpers(hx);
            }
            else
            {
                helpersWindow.MoveTo(hx, bottom - height);
            }
        }

        private void RenderHelpers(int hx)
        {
            int w, h;
            helpersPixel = pixel;
            helpersDirty = false;
            helpersWindow.Buffer = helpersArt.Render(pixel, dpi / 96.0, helpersGrowLeft, helpersWindow.Buffer, out w, out h);
            helpersWindow.Present(helpersWindow.Buffer, w, h, hx, bottom - h);
        }

        private void StepHelpers()
        {
            if (helpersWindow == null || !helpersWindow.Shown || reduceMotion || helpersArt == null) return;
            if (helpersArt.Step()) RenderHelpers(helpersWindow.X);
        }

        /// A burst of sparks and dust where he took off, that plays once and goes.
        private void LeaveBurst()
        {
            Animation art;
            if (asideNow || !sprites.Animations.TryGetValue("puff", out art) || art.Frames.Count == 0) return;
            if (puff == null) puff = new Companion();
            puffFrame = 0;
            puffTicks = 0;
            puffing = true;
            int w, h;
            puff.Buffer = Painter.Render(sprites, art.Frames[0].Pixels, pixel, false, puff.Buffer, out w, out h);
            puff.Present(puff.Buffer, w, h, x, bottom - h);
            puff.Show(window.Handle);
        }

        private void StepPuff()
        {
            if (!puffing || puff == null) return;
            Animation art;
            if (!sprites.Animations.TryGetValue("puff", out art)) return;
            if (++puffTicks < Math.Max(1, art.Frames[puffFrame].Hold)) return;
            puffTicks = 0;
            puffFrame++;
            if (puffFrame >= art.Frames.Count)
            {
                puffing = false;
                puff.Hide();
                return;
            }
            int w, h;
            puff.Buffer = Painter.Render(sprites, art.Frames[puffFrame].Pixels, pixel, false, puff.Buffer, out w, out h);
            puff.Present(puff.Buffer, w, h, puff.X, puff.Y);
        }

        private void PlaceCompanions()
        {
            if (candle != null && candle.Shown)
            {
                if (candle.Width != width) RenderCandle();
                else candle.MoveTo(x + 14 * pixel, bottom - candle.Height);
            }
            if (helpersWindow != null && helpersWindow.Shown) PlaceHelpers();
        }

        /// Other topmost windows come and go; keep his things just under him.
        private void KeepCompanionsBelow()
        {
            IntPtr him = window.Handle;
            if (candle != null && candle.Shown) candle.Form.KeepBelow(him);
            if (helpersWindow != null && helpersWindow.Shown) helpersWindow.Form.KeepBelow(him);
        }

        /// A bubble that's up when he moves goes with him. Bubble.cs has no
        /// way to move one yet, so this borrows its fields; without them the
        /// bubble just stays where it was.
        private void FollowBubble()
        {
            if (!bubble.IsVisible) return;
            if (!bubbleFieldsTried)
            {
                bubbleFieldsTried = true;
                BindingFlags flags = BindingFlags.Instance | BindingFlags.NonPublic;
                bubbleForm = typeof(Bubble).GetField("form", flags);
                bubbleLayout = typeof(Bubble).GetField("layout", flags);
                bubblePlacement = typeof(Bubble).GetField("lastPlacement", flags);
            }
            if (bubbleForm == null || bubbleLayout == null || bubblePlacement == null) return;
            LayeredForm form = bubbleForm.GetValue(bubble) as LayeredForm;
            BubbleLayout layout = bubbleLayout.GetValue(bubble) as BubbleLayout;
            BubblePlacement last = bubblePlacement.GetValue(bubble) as BubblePlacement;
            if (form == null || layout == null || last == null || !form.IsHandleCreated) return;
            Rectangle speaker = SpeakerRect();
            Rectangle work, monitor;
            DeskNative.MonitorAt(speaker, out work, out monitor);
            BubblePlacement placed = Bubble.Place(layout, speaker, work);
            if (placed.TailDown == last.TailDown && placed.TailX == last.TailX)
            {
                if (placed.X == last.X && placed.Y == last.Y) return;
                last.X = placed.X;
                last.Y = placed.Y;
                form.MoveTo(placed.X, placed.Y);
                return;
            }
            int w, h;
            int[] art = Bubble.Render(layout, placed, out w, out h);
            form.Present(art, w, h, placed.X, placed.Y);
            bubblePlacement.SetValue(bubble, placed);
        }

        // ------------------------------------------------------------- menu

        partial void AddDeskMenu(ContextMenu target)
        {
            target.MenuItems.Add(Item("Stand on Your Window", delegate { TogglePerch(); }, PerchOn));
            target.MenuItems.Add(Item("Headphones with Music", delegate { ToggleGroove(); }, GrooveEnabled));
            if (GrooveEnabled && music != null && music.HeardApps.Count > 0)
            {
                // Ignored ones included, so they can be ticked back in.
                MenuItem from = new MenuItem("Music From");
                foreach (string heard in music.HeardApps)
                {
                    string exe = heard;
                    from.MenuItems.Add(Item(music.FriendlyName(exe), delegate { ToggleMusicSource(exe); },
                        !musicIgnored.Contains(exe)));
                }
                target.MenuItems.Add(from);
            }
            target.MenuItems.Add(Item(sitUntil.HasValue ? "End Our Sit" : "Sit with Me · 25 Minutes",
                delegate { ToggleSit(); }, false));
            target.MenuItems.Add(Item("Take a Breath", delegate { ToggleBreath(); }, breathing));
        }

        // ------------------------------------------------------------ tests

        /// RUBIN_DEBUG=1 only: one word in <state>\desk-command, read and
        /// removed within a second, the Windows twin of the Mac's state.sh
        /// words. stroll | fling <dx> <dy> (DIPs/s, down positive) | sit |
        /// breathe | away | back | rehop | pose <name> | react <name> |
        /// phones <seconds>
        private void DeskCommands()
        {
            string file = Path.Combine(Paths.StateBase, "desk-command");
            if (!File.Exists(file)) return;
            string text;
            try
            {
                text = File.ReadAllText(file).Trim();
                File.Delete(file);
            }
            catch (Exception)
            {
                return;
            }
            Log.Verbose("desk command: " + text);
            string[] parts = text.Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries);
            if (parts.Length == 0) return;
            double scale = dpi / 96.0, dx, dy;
            switch (parts[0])
            {
                case "stroll":
                    if (current == "idle") StartStroll();
                    break;
                case "fling":
                    if (parts.Length == 3 && double.TryParse(parts[1], System.Globalization.NumberStyles.Float,
                            System.Globalization.CultureInfo.InvariantCulture, out dx)
                        && double.TryParse(parts[2], System.Globalization.NumberStyles.Float,
                            System.Globalization.CultureInfo.InvariantCulture, out dy) && !Sitting && !breathing)
                    {
                        heldWithPhones = IsMusicState(current);
                        ThrowHim(dx * scale, dy * scale);
                    }
                    break;
                case "sit": ToggleSit(); break;
                case "breathe": ToggleBreath(); break;
                case "away": pretendAway = true; break;
                case "back": pretendAway = false; break;
                case "rehop": SetPerchedOn(PerchUnknown); break;
                case "pose":
                    if (parts.Length == 2) Request(parts[1]);
                    break;
                case "react":
                    if (parts.Length == 2) Log.Verbose("react " + parts[1] + ": " + (React(parts[1]) ? "yes" : "not now"));
                    break;
                case "phones":
                    if (parts.Length == 2 && double.TryParse(parts[1], System.Globalization.NumberStyles.Float,
                            System.Globalization.CultureInfo.InvariantCulture, out dx))
                        HeadphonesFor(dx);
                    break;
            }
        }
    }
}
