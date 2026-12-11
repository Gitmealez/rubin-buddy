// Checks windows\src\DeskLogic.cs on its own: where he stands on a window,
// where a drop puts his spot, how a throw flies, how a jump is shaped, when
// music counts, and the presence clock rules. Compiled and run by
// check-desk-logic.ps1 with the same C# 5 compiler that builds Rick.

using System;
using System.Drawing;

namespace Rick
{
    internal static class DeskLogicTests
    {
        private static int failures;

        private static void Check(string name, bool ok)
        {
            Console.WriteLine((ok ? "ok   " : "FAIL ") + name);
            if (!ok) failures++;
        }

        private static void Near(string name, double actual, double expected, double tolerance)
        {
            bool ok = Math.Abs(actual - expected) <= tolerance;
            Console.WriteLine((ok ? "ok   " : "FAIL ") + name + (ok ? "" : " (got " + actual + ", expected " + expected + ")"));
            if (!ok) failures++;
        }

        private static int Main()
        {
            Perching();
            Dropping();
            Hopping();
            Flying();
            Music();
            Presence();
            Console.WriteLine(failures == 0 ? "all passed" : failures + " FAILED");
            return failures == 0 ? 0 : 1;
        }

        // A 200% monitor: 2 px per DIP. Him: 130 x 190, two sprite rows of 5 px below his feet.
        private const double Scale = 2;
        private const int W = 130, H = 190, Below = 10;
        private static readonly Rectangle Area = new Rectangle(0, 0, 1920, 1040);

        private static void Perching()
        {
            int left, bottom;
            Rectangle frame = new Rectangle(100, 300, 800, 500);
            bool ok = PerchMath.Origin(frame, Area, true, W, H, Below, Scale, 0.85, null, out left, out bottom);
            Check("a window with room above: he stands on it", ok);
            Check("feet on its top edge, shadow over it", bottom == frame.Top + Below);
            // corners 60 px: from 160 to 900 - 60 - 130 = 710; 85% along
            Check("85% along, clear of the corners (" + left + ")", left == 160 + PerchMath.Round(550 * 0.85));
            PerchMath.Origin(frame, Area, true, W, H, Below, Scale, 0, null, out left, out bottom);
            Check("spot 0: just clear of the left corner", left == 160);
            PerchMath.Origin(frame, Area, true, W, H, Below, Scale, 1, null, out left, out bottom);
            Check("spot 1: just clear of the right corner", left == 710);

            Rectangle maximized = Area;
            ok = PerchMath.Origin(maximized, Area, true, W, H, Below, Scale, 0.85, null, out left, out bottom);
            Check("maximized: still somewhere to stand", ok);
            Check("maximized: inside, under the toolbar band (top " + (bottom - H) + ")",
                bottom - H == PerchMath.Round(PerchMath.ToolbarBandDips * Scale));
            Check("maximized: at the right, inside the margin",
                left == Area.Right - PerchMath.Round(PerchMath.MarginDips * Scale) - W);

            Rectangle nearTop = new Rectangle(100, 100, 800, 500);
            PerchMath.Origin(nearTop, Area, true, W, H, Below, Scale, 0.85, null, out left, out bottom);
            Check("too close to the top for him: inside instead", bottom - H >= nearTop.Top);

            Check("too narrow to stand on",
                !PerchMath.Origin(new Rectangle(100, 300, 240, 400), Area, true, W, H, Below, Scale, 0.85, null,
                    out left, out bottom));

            PerchMath.Origin(frame, Area, true, W, H, Below, Scale, 0.85, new double[] { 0, 0 }, out left, out bottom);
            Rectangle inside = PerchMath.InsideRange(frame, W, H, Scale);
            Check("an app's own spot wins over the top edge", left == inside.Left && bottom == inside.Bottom);
            Check("bottom-left spot keeps the margin", bottom == frame.Bottom - PerchMath.Round(PerchMath.MarginDips * Scale));

            PerchMath.Origin(new Rectangle(100, -200, 800, 700), Area, false, W, H, Below, Scale, 0.85, null,
                out left, out bottom);
            Check("top edge off every screen: inside, on screen", bottom - H >= Area.Top && bottom > 0);

            PerchMath.Origin(new Rectangle(1500, 300, 800, 500), Area, true, W, H, Below, Scale, 1, null,
                out left, out bottom);
            Check("a window hanging off the right: never off the screen", left == Area.Right - W);
        }

        private static void Dropping()
        {
            Rectangle frame = new Rectangle(100, 300, 800, 500);
            double spot, sx, sy;
            int left, bottom;
            PerchMath.Origin(frame, Area, true, W, H, Below, Scale, 0.3, null, out left, out bottom);
            int kind = PerchMath.Drop(frame, left, bottom, W, H, Below, Scale, out spot, out sx, out sy);
            Check("dropped on the edge counts as the edge", kind == PerchMath.DropOnEdge);
            Near("and its spot is where he was let go", spot, 0.3, 0.005);
            kind = PerchMath.Drop(frame, left, bottom + 30, W, H, Below, Scale, out spot, out sx, out sy);
            Check("a little below the edge still snaps to it", kind == PerchMath.DropOnEdge);

            Rectangle inside = PerchMath.InsideRange(frame, W, H, Scale);
            int dropX = inside.Left + inside.Width / 4, dropBottom = inside.Bottom - inside.Height / 2;
            kind = PerchMath.Drop(frame, dropX, dropBottom, W, H, Below, Scale, out spot, out sx, out sy);
            Check("dropped inside the window", kind == PerchMath.DropInside);
            Near("x fraction from the left", sx, 0.25, 0.01);
            Near("y fraction from the bottom", sy, 0.5, 0.01);
            PerchMath.Origin(frame, Area, true, W, H, Below, Scale, 0.85, new double[] { sx, sy }, out left, out bottom);
            Check("that spot brings him back to the same place (" + left + "," + bottom + ")",
                Math.Abs(left - dropX) <= 1 && Math.Abs(bottom - dropBottom) <= 1);

            kind = PerchMath.Drop(frame, 1500, 1000, W, H, Below, Scale, out spot, out sx, out sy);
            Check("dropped elsewhere changes nothing", kind == PerchMath.DropOutside);

            Near("landing on the edge sets the spot", PerchMath.SpotOnEdge(frame, 710, W, Scale, 0.5), 1, 0.0001);

            string app;
            double x, y;
            Check("app spots survive the prefs round trip",
                PerchMath.ParseSpot(PerchMath.FormatSpot("wispr flow.exe", 0.25, 0.5), out app, out x, out y)
                && app == "wispr flow.exe" && x == 0.25 && y == 0.5);
            Check("a mangled spot is ignored", !PerchMath.ParseSpot("notepad.exe|zero|1", out app, out x, out y));
        }

        private static void Hopping()
        {
            HopPlan hop = HopPlan.Make(100 * Scale, Scale, true, false, 18);
            Check("a short way: a hop, no charge", hop.Leaps && !hop.Charged);
            Near("hop wind-up is a crouch", hop.WindUp, 4.0 / 30, 1e-9);
            Near("hop time", hop.Duration, 0.3 + 100.0 / 1500, 1e-9);
            Near("hop height in pixels", hop.Height, (24 + 100 * 0.14) * Scale, 1e-9);

            hop = HopPlan.Make(600 * Scale, Scale, true, false, 18);
            Check("a long way: the charged jump", hop.Leaps && hop.Charged);
            Near("the charge runs to its glint", hop.WindUp, 18 / 30.0, 1e-9);
            Near("jump time", hop.Duration, 0.5 + 600.0 / 2200, 1e-9);
            Near("jump height", hop.Height, Math.Min(170, 60 + 600 * 0.15) * Scale, 1e-9);
            Check("two turns of the tuck", hop.Spins == 2);
            Near("never longer than a second", HopPlan.Make(5000 * Scale, Scale, true, false, 18).Duration, 1.0, 1e-9);

            Check("headphones on, a short way: he glides", !HopPlan.Make(100 * Scale, Scale, true, true, 18).Leaps);
            Check("headphones on, far: the full jump", HopPlan.Make(300 * Scale, Scale, true, true, 18).Charged);
            hop = HopPlan.Make(300 * Scale, Scale, false, false, 18);
            Check("seated or holding a prop: a glide, no wind-up", !hop.Leaps && hop.WindUp == 0);

            int x, b;
            HopPlan.At(0, 100, 500, 900, 300, 200, out x, out b);
            Check("starts where he was", x == 100 && b == 500);
            HopPlan.At(1, 100, 500, 900, 300, 200, out x, out b);
            Check("ends where he's going", x == 900 && b == 300);
            HopPlan.At(0.5, 100, 500, 900, 300, 200, out x, out b);
            Check("the top of the arc is up by its height", x == 500 && b == 400 - 200);

            Check("arms up first", HopPlan.FlipFrame(0.05, 2, true) == 0);
            Check("upright as he lands, going right", HopPlan.FlipFrame(1, 2, true) == 1);
            Check("upright as he lands, going left", HopPlan.FlipFrame(1, 2, false) == 1);
            bool turns = false;
            for (double t = 0.12; t < 1; t += 0.02) if (HopPlan.FlipFrame(t, 2, true) != 1) turns = true;
            Check("and turns on the way", turns);
        }

        private static void Flying()
        {
            Rectangle none = Rectangle.Empty;
            Flight flight = new Flight(800, 600, 3000, -1500, Scale, false);
            bool bounced = false, inside = true;
            double age = 0;
            for (int i = 0; i < 400 && !flight.Landed; i++)
            {
                double before = flight.VX;
                age += 1 / 30.0;
                flight.Step(1 / 30.0, age, Area, W, H, Below, Scale, 5, none, false);
                if (before > 0 && flight.VX < 0) bounced = true;
                if (flight.X < Area.Left || flight.X + W > Area.Right) inside = false;
            }
            Check("thrown right: off the wall", bounced);
            Check("never leaves the screen sideways", inside);
            Check("comes down", flight.Landed);
            Check("on the bottom of the work area, feet on it", Math.Abs(flight.Bottom - (Area.Bottom + Below)) < 0.5);
            Check("not on a window", !flight.OnWindowTop);

            Rectangle window = new Rectangle(600, 700, 700, 300);
            flight = new Flight(800, 500, 0, 0, Scale, true);
            age = 0;
            for (int i = 0; i < 200 && !flight.Landed; i++)
            {
                age += 1 / 30.0;
                flight.Step(1 / 30.0, age, Area, W, H, Below, Scale, 5, window, true);
            }
            Check("dropped over his window: lands on its top", flight.Landed && flight.OnWindowTop);
            Check("feet on its edge", Math.Abs(flight.Bottom - (window.Top + Below)) < 0.5);

            flight = new Flight(800, 900, 0, 0, Scale, false);
            age = 0;
            for (int i = 0; i < 200 && !flight.Landed; i++)
            {
                age += 1 / 30.0;
                flight.Step(1 / 30.0, age, Area, W, H, Below, Scale, 5, window, true);
            }
            Check("already below the window's top: falls past it", flight.Landed && !flight.OnWindowTop);

            flight = new Flight(800, 250, 0, -6000, Scale, false);
            flight.Step(1 / 30.0, 0.03, Area, W, H, Below, Scale, 5, none, false);
            Check("off the ceiling, heading down", flight.VY > 0 && flight.Bottom - H >= Area.Top);

            flight = new Flight(800, 600, 20000, 0, Scale, false);
            Near("the fastest throw is capped", flight.VX, Flight.MaxSpeed * Scale, 1e-6);

            flight = new Flight(800, 600, 0, 0, Scale, false);
            flight.Step(1 / 30.0, 4.5, Area, W, H, Below, Scale, 5, none, false);
            Check("never flies forever", flight.Landed);

            flight = new Flight(100, 600, 2000, 0, Scale, false);
            flight.Step(1 / 30.0, 0.5, Area, W, H, Below, Scale, 5, none, false);
            Check("tumbles forward in the air", flight.Frame(0.5) >= 1 && flight.Frame(0.05) == 0);

            // Letting go: the speed over the last tenth of a second.
            DragTrail trail = new DragTrail();
            double vx, vy;
            for (int i = 0; i <= 20; i++) trail.Add(i * 0.01, 1000 - i * 20, 500 + i * 5);
            Check("let go mid-swing: thrown", trail.Velocity(0.21, out vx, out vy));
            Near("leftward speed", vx, -2000, 1);
            Near("downward speed", vy, 500, 1);
            Check("let go after stopping: dropped", !trail.Velocity(0.40, out vx, out vy));
            trail.Clear();
            for (int i = 0; i <= 20; i++) trail.Add(i * 0.01, 1000 - i * 20, 500);
            for (int i = 1; i <= 10; i++) trail.Add(0.2 + i * 0.02, 600, 500);  // the window moving under a still cursor
            Check("a still cursor isn't motion", !trail.Velocity(0.41, out vx, out vy));
            trail.Clear();
            trail.Add(0, 100, 100);
            Check("a single point is no throw", !trail.Velocity(0.01, out vx, out vy));
            Check("a throw past the threshold", 2000 > Flight.ThrowFrom * Scale && 500 < Flight.ThrowFrom * Scale);
        }

        private static void Music()
        {
            MusicDebounce music = new MusicDebounce();
            Check("one second of sound isn't music", !music.Feed(true));
            Check("two isn't either", !music.Feed(true));
            Check("three is", music.Feed(true) && music.Heard);
            Check("a gap of a second changes nothing", !music.Feed(false) && music.Heard);
            music.Feed(true);
            Check("and the count starts over", music.Disagreements == 0);
            Check("quiet: one", !music.Feed(false));
            Check("quiet: two", !music.Feed(false));
            Check("quiet: three", !music.Feed(false));
            Check("quiet: four, and it stops", music.Feed(false) && !music.Heard);
        }

        private static void Presence()
        {
            Check("11 pm is night", PresenceRules.IsNight(23, 23, 5));
            Check("4 am is night", PresenceRules.IsNight(4, 23, 5));
            Check("5 am isn't", !PresenceRules.IsNight(5, 23, 5));
            Check("noon isn't", !PresenceRules.IsNight(12, 23, 5));
            Check("forced night is always night", PresenceRules.IsNight(12, 0, 24) && PresenceRules.IsNight(0, 0, 24));
            Check("ISO week, midweek", PresenceRules.WeekKey(new DateTime(2026, 12, 10)) == "2026-W50");
            Check("ISO week, a Friday that belongs to last year",
                PresenceRules.WeekKey(new DateTime(2021, 1, 1)) == "2020-W53");
            Check("ISO week, a Monday that belongs to next year",
                PresenceRules.WeekKey(new DateTime(2024, 12, 30)) == "2025-W01");
            Check("a day key", PresenceRules.DayKey(new DateTime(2026, 3, 4, 23, 59, 0)) == "2026-03-04");
            Check("away and asleep end when you're back",
                PresenceRules.WakesOnReturn("away") && PresenceRules.WakesOnReturn("asleep")
                && !PresenceRules.WakesOnReturn("night") && !PresenceRules.WakesOnReturn("long"));
        }
    }
}
