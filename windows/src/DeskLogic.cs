// The arithmetic behind what Rick does on the desktop, kept free of windows,
// timers and WinForms so windows\tests\check-desk-logic.ps1 can compile it on
// its own and check it: where he stands on a window, where a drop puts his
// spot, how a throw flies, how a jump is shaped, when music counts, and the
// clock rules for being away.
//
// Everything is in physical pixels with y growing downward, the Windows way.
// "left" is his window's left edge and "bottom" its bottom edge, like
// Buddy.x and Buddy.bottom. `scale` is the monitor's DPI / 96, which turns the
// Mac's points into pixels.

using System;
using System.Drawing;
using System.Globalization;

namespace Rick
{
    internal static class PerchMath
    {
        /// Clear of a window's rounded corners, in DIPs (the Mac's points).
        public const double CornerDips = 30;
        /// Kept clear inside a window: a margin all round...
        public const double MarginDips = 16;
        /// ...and the title bar and toolbar band at the top.
        public const double ToolbarBandDips = 92;
        /// A drop this close to a window's top edge counts as on it.
        public const double EdgeSnapDips = 40;

        /// Where he stands on a window. On its top edge when there's room above
        /// it, `perchSpot` of the way along, clear of the corners. A maximized
        /// window has none, so he goes inside it: top-right under the toolbar by
        /// default, or wherever you last put him in that app (`appSpot`, x from
        /// the left and y from the bottom, as fractions). False when the window
        /// is too narrow to stand on. `area` is the work area of the monitor
        /// nearest the window's top edge; `topOnScreen` whether that edge is on
        /// a monitor at all (dragged half off the top, it isn't).
        public static bool Origin(Rectangle frame, Rectangle area, bool topOnScreen, int w, int h, int below,
            double scale, double perchSpot, double[] appSpot, out int left, out int bottom)
        {
            left = 0;
            bottom = 0;
            int corner = Round(CornerDips * scale);
            if (frame.Width - corner * 2 <= w) return false;
            int onTop = frame.Top + below;
            if (appSpot == null && topOnScreen && onTop - h >= area.Top)
            {
                int low = frame.Left + corner, high = frame.Right - corner - w;
                left = low + Round((high - low) * Clamp01(perchSpot));
                bottom = onTop;
            }
            else
            {
                Rectangle inside = InsideRange(frame, w, h, scale);
                double sx = appSpot != null ? appSpot[0] : 1, sy = appSpot != null ? appSpot[1] : 1;
                left = inside.X + Round(inside.Width * Clamp01(sx));
                bottom = inside.Bottom - Round(inside.Height * Clamp01(sy));
            }
            OnScreen(area, w, h, below, ref left, ref bottom);
            return true;
        }

        /// The positions he can take inside a window, as a rectangle of
        /// (left, bottom) values: X..Right for his left edge, Y..Bottom for his
        /// bottom edge, Bottom being the lowest he goes.
        public static Rectangle InsideRange(Rectangle frame, int w, int h, double scale)
        {
            int margin = Round(MarginDips * scale), band = Round(ToolbarBandDips * scale);
            int width = Math.Max(0, frame.Width - margin * 2 - w);
            int height = Math.Max(0, frame.Height - margin - band - h);
            int lowest = frame.Bottom - margin;
            return new Rectangle(frame.Left + margin, lowest - height, width, height);
        }

        /// Never off the work area: his feet may reach its bottom edge, with
        /// the contact shadow just below it.
        public static void OnScreen(Rectangle area, int w, int h, int below, ref int left, ref int bottom)
        {
            left = Math.Min(Math.Max(left, area.Left), area.Right - w);
            bottom = Math.Min(Math.Max(bottom, area.Top + h), area.Bottom + below);
        }

        public const int DropOutside = 0, DropOnEdge = 1, DropInside = 2;

        /// Let go over the window he's standing on: on its top edge sets how far
        /// along it he stands (spot); inside it sets his spot in that app
        /// (spotX, spotY); anywhere else changes nothing.
        public static int Drop(Rectangle frame, int left, int bottom, int w, int h, int below, double scale,
            out double spot, out double spotX, out double spotY)
        {
            spot = double.NaN;
            spotX = 1;
            spotY = 1;
            int corner = Round(CornerDips * scale);
            int feet = bottom - below;
            int midX = left + w / 2, midY = bottom - h / 2;
            if (Math.Abs(feet - frame.Top) < EdgeSnapDips * scale && midX > frame.Left && midX < frame.Right)
            {
                int span = frame.Width - corner * 2 - w;
                if (span > 0) spot = Clamp01((left - frame.Left - corner) / (double)span);
                return DropOnEdge;
            }
            if (frame.Contains(midX, midY))
            {
                Rectangle inside = InsideRange(frame, w, h, scale);
                spotX = inside.Width > 0 ? Clamp01((left - inside.X) / (double)inside.Width) : 1;
                spotY = inside.Height > 0 ? Clamp01((inside.Bottom - bottom) / (double)inside.Height) : 1;
                return DropInside;
            }
            return DropOutside;
        }

        /// Landed on a window's top edge: how far along it, as a spot.
        public static double SpotOnEdge(Rectangle frame, int left, int w, double scale, double fallback)
        {
            int corner = Round(CornerDips * scale);
            int span = frame.Width - corner * 2 - w;
            return span > 0 ? Clamp01((left - frame.Left - corner) / (double)span) : fallback;
        }

        public static double Clamp01(double v)
        {
            if (double.IsNaN(v)) return 1;
            return v < 0 ? 0 : v > 1 ? 1 : v;
        }

        public static int Round(double v)
        {
            return (int)Math.Round(v, MidpointRounding.AwayFromZero);
        }

        /// "app|x|y" for prefs, which keep lists of strings.
        public static string FormatSpot(string app, double x, double y)
        {
            return app + "|" + x.ToString("0.####", CultureInfo.InvariantCulture) + "|"
                + y.ToString("0.####", CultureInfo.InvariantCulture);
        }

        public static bool ParseSpot(string entry, out string app, out double x, out double y)
        {
            app = null;
            x = y = 1;
            if (entry == null) return false;
            string[] parts = entry.Split('|');
            if (parts.Length != 3 || parts[0].Length == 0) return false;
            if (!double.TryParse(parts[1], NumberStyles.Float, CultureInfo.InvariantCulture, out x)) return false;
            if (!double.TryParse(parts[2], NumberStyles.Float, CultureInfo.InvariantCulture, out y)) return false;
            app = parts[0];
            x = Clamp01(x);
            y = Clamp01(y);
            return true;
        }
    }

    /// The shape of a jump between two spots: the Mac's numbers, in points,
    /// turned into pixels with `scale`.
    internal sealed class HopPlan
    {
        /// Shorter than this (points), a jump is a hop: no charge, no spin.
        public const double ChargedFrom = 120;
        /// Shorter than this it's a nudge, not a journey: he just moves.
        public const double NudgeUnder = 8;

        public bool Leaps;
        public bool Charged;
        public double WindUp;     // seconds of crouch before liftoff
        public double Duration;   // seconds in the air
        public double Height;     // pixels at the top of the arc
        public int Spins;         // whole turns of the tuck

        /// `leapingPose`: what he's doing now lets him jump (anything holding a
        /// prop, or sitting, glides). With the headphones on there's only the
        /// full jump; a short way, he glides.
        public static HopPlan Make(double distancePixels, double scale, bool leapingPose, bool phones, int chargeTicks)
        {
            double d = distancePixels / scale;
            HopPlan plan = new HopPlan();
            plan.Leaps = leapingPose && (!phones || d >= ChargedFrom);
            plan.Charged = plan.Leaps && d >= ChargedFrom;
            plan.WindUp = plan.Charged ? chargeTicks / 30.0 : plan.Leaps ? 4.0 / 30 : 0;
            plan.Duration = plan.Charged ? Math.Min(1.0, 0.5 + d / 2200) : Math.Min(0.6, 0.3 + d / 1500);
            plan.Height = (plan.Charged ? Math.Min(170, 60 + d * 0.15) : Math.Min(150, 24 + d * 0.14)) * scale;
            plan.Spins = Math.Max(1, (int)Math.Round(plan.Duration / 0.45, MidpointRounding.AwayFromZero));
            return plan;
        }

        /// Linear across, a parabola up and down.
        public static void At(double t, int fromX, int fromBottom, int toX, int toBottom, double height,
            out int x, out int bottom)
        {
            x = PerchMath.Round(fromX + (toX - fromX) * t);
            bottom = PerchMath.Round(fromBottom + (toBottom - fromBottom) * t - height * 4 * t * (1 - t));
        }

        /// The tuck: arms up for the first eighth, then a quarter turn at a
        /// time in the direction of travel, upright as he lands. 0 is the
        /// arms-up frame, 1-4 the turn.
        public static int FlipFrame(double t, int spins, bool rightward)
        {
            if (t < 0.12) return 0;
            int quarters = spins * 4;
            int spin = Math.Min(quarters, (int)((t - 0.12) / 0.88 * (quarters + 1)));
            int turn = rightward ? spin % 4 : (4 - spin % 4) % 4;
            return 1 + turn;
        }
    }

    /// Thrown: gravity, the walls and the ceiling, until he comes down on the
    /// window he lives on or the bottom of the work area.
    internal sealed class Flight
    {
        /// Points per second squared, and the fastest throw, in points/s.
        public const double Gravity = 2600;
        public const double MaxSpeed = 3200;
        /// A release slower than this (points/s) is a drop, not a throw.
        public const double ThrowFrom = 650;

        public double X;        // his window's left
        public double Bottom;   // his window's bottom
        public double VX;       // pixels per second
        public double VY;       // pixels per second, down is positive
        public double Spin;
        public bool Phones;

        public bool Landed;
        public bool OnWindowTop;

        public Flight(double x, double bottom, double vx, double vy, double scale, bool phones)
        {
            double speed = Math.Sqrt(vx * vx + vy * vy);
            double cap = MaxSpeed * scale;
            double k = speed > cap ? cap / speed : 1;
            X = x;
            Bottom = bottom;
            VX = vx * k;
            VY = vy * k;
            Phones = phones;
        }

        /// One step. `frame` is the top of the window he's perched on, when
        /// there is one. After landing, Bottom is where he stands.
        public void Step(double dt, double age, Rectangle area, int w, int h, int below, double scale, int pixel,
            Rectangle frame, bool hasFrame)
        {
            if (Landed) return;
            dt = Math.Min(0.05, Math.Max(0, dt));
            VY += Gravity * scale * dt;
            double nx = X + VX * dt, nb = Bottom + VY * dt;
            // Off the walls and the ceiling, losing some speed each time.
            if (nx < area.Left) { nx = area.Left; VX = Math.Abs(VX) * 0.55; }
            if (nx + w > area.Right) { nx = area.Right - w; VX = -Math.Abs(VX) * 0.55; }
            if (nb - h < area.Top) { nb = area.Top + h; VY = Math.Abs(VY) * 0.3; }
            // Coming down onto the top of his window, or the bottom of the screen.
            double feetBefore = Bottom - below, feetNow = nb - below, mid = nx + w / 2.0;
            double ground = double.NaN;
            if (hasFrame && VY > 0 && feetBefore <= frame.Top + 1 && feetNow >= frame.Top
                && mid > frame.Left && mid < frame.Right)
                ground = frame.Top;
            else if (feetNow >= area.Bottom)
                ground = area.Bottom;
            else if (age > 4)
                ground = feetNow;  // never fly forever
            if (!double.IsNaN(ground))
            {
                Landed = true;
                OnWindowTop = hasFrame && Math.Abs(ground - frame.Top) < 1;
                X = nx;
                Bottom = ground + below;
                return;
            }
            // Tumbling forward in the direction he's going.
            Spin += VX * dt / (Math.Max(1, pixel) * 9.0);
            X = nx;
            Bottom = nb;
        }

        /// 0 for the first tenth of a second, then a quarter turn at a time.
        public int Frame(double age)
        {
            if (age < 0.1) return 0;
            int quarter = (((int)Math.Floor(Spin)) % 4 + 4) % 4;
            return 1 + quarter;
        }
    }

    /// Where the cursor was over the last moments of a drag, in a fixed ring
    /// (no allocations while he's carried about), for the speed of a throw.
    internal sealed class DragTrail
    {
        private const int Size = 32;
        private readonly double[] times = new double[Size];
        private readonly int[] xs = new int[Size];
        private readonly int[] ys = new int[Size];
        private int count;
        private int next;

        public void Clear()
        {
            count = 0;
            next = 0;
        }

        /// A move to where the cursor already was (Windows sends one when the
        /// window moves under a still cursor) isn't motion: skipped, so a drag
        /// that stopped reads as stopped.
        public void Add(double time, int x, int y)
        {
            if (count > 0)
            {
                int last = (next - 1 + Size) % Size;
                if (xs[last] == x && ys[last] == y) return;
            }
            times[next] = time;
            xs[next] = x;
            ys[next] = y;
            next = (next + 1) % Size;
            if (count < Size) count++;
        }

        /// Speed over the last tenth of a second, in pixels per second. A drag
        /// that stopped before letting go is a drop, not a throw: false.
        public bool Velocity(double now, out double vx, out double vy)
        {
            vx = vy = 0;
            if (count < 2) return false;
            int last = (next - 1 + Size) % Size;
            int first = last;
            for (int k = 1; k < count; k++)
            {
                int i = (last - k + Size) % Size;
                if (times[last] - times[i] > 0.1) break;
                first = i;
            }
            double span = times[last] - times[first];
            if (now - times[last] >= 0.06 || span <= 0.01) return false;
            vx = (xs[last] - xs[first]) / span;
            vy = (ys[last] - ys[first]) / span;
            return true;
        }
    }

    /// Music counts after three seconds of steady sound and stops after four
    /// of quiet: one look a second, and a ding is not a song.
    internal sealed class MusicDebounce
    {
        public const int OnAfter = 3;
        public const int OffAfter = 4;
        public bool Heard;
        public int Disagreements;

        /// One look's answer; true when the verdict changed.
        public bool Feed(bool now)
        {
            Disagreements = now == Heard ? 0 : Disagreements + 1;
            if (Disagreements >= (now ? OnAfter : OffAfter))
            {
                Heard = now;
                Disagreements = 0;
                return true;
            }
            return false;
        }

        public void Reset(bool heard)
        {
            Heard = heard;
            Disagreements = 0;
        }
    }

    /// Being away, being up late, a week's end.
    internal static class PresenceRules
    {
        public static bool IsNight(int hour, int start, int end)
        {
            if (start == end) return false;
            if (start < end) return hour >= start && hour < end;
            return hour >= start || hour < end;
        }

        public static string DayKey(DateTime local)
        {
            return local.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
        }

        /// ISO week, like "2026-W50".
        public static string WeekKey(DateTime local)
        {
            DateTime day = local.Date;
            // The ISO year is the year of this week's Thursday.
            int dow = ((int)day.DayOfWeek + 6) % 7;  // Monday 0
            DateTime thursday = day.AddDays(3 - dow);
            int week = (thursday.DayOfYear - 1) / 7 + 1;
            return thursday.Year.ToString(CultureInfo.InvariantCulture) + "-W"
                + week.ToString("00", CultureInfo.InvariantCulture);
        }

        /// The kind of sit he's in decides what ends it: "away" ends when you
        /// come back, "asleep" too (with a stretch), "night" in the morning,
        /// "long" when the task finishes.
        public static bool WakesOnReturn(string sitReason)
        {
            return sitReason == "away" || sitReason == "asleep";
        }
    }
}
