// His settings (2.0), in the tray menu after Start with Windows: Chatter,
// Text Size and Beta Updates, as on the Mac.

using System;
using System.IO;
using System.Windows.Forms;

namespace Rick
{
    internal sealed partial class Buddy
    {
        private static readonly string[] ChatterNames = { "Silent", "Quiet", "Normal", "Talkative" };
        private static readonly int[][] ChatterRanges = { null, new[] { 300, 900 }, new[] { 150, 420 }, new[] { 45, 120 } };
        /// Silent: the next unprompted line is ten years away.
        private const int SilentSeconds = 10 * 365 * 86400;
        private static readonly int[] TextSizes = { 13, 15, 18, 22 };

        /// Applied while he's being made, before his first word; RUBIN_CHATTER
        /// (read in Start) still wins for that run.
        internal readonly bool SavedSettingsApplied = ApplySavedSettings();

        private static bool ApplySavedSettings()
        {
            try
            {
                Prefs saved = new Prefs(true);
                Bubble.TextSize = ClampTextSize(saved.GetDouble("textSize", 15));
                int index = Array.IndexOf(ChatterNames, saved.GetString("chatter", "Normal"));
                if (index >= 0) ApplyChatter(index);
            }
            catch (Exception e)
            {
                Log.Write("settings: " + e.Message);
            }
            return true;
        }

        partial void AddSettingsMenu(ContextMenu target)
        {
            MenuItem chatter = new MenuItem("Chatter");
            string current = CurrentChatter();
            for (int i = 0; i < ChatterNames.Length; i++)
            {
                int index = i;
                MenuItem choice = Item(ChatterNames[i], delegate { SetChatter(index); }, ChatterNames[i] == current);
                choice.RadioCheck = true;
                chatter.MenuItems.Add(choice);
            }
            target.MenuItems.Add(chatter);

            MenuItem text = new MenuItem("Text Size");
            foreach (int size in TextSizes)
            {
                int chosen = size;
                MenuItem choice = Item(size + " pt", delegate { SetTextSize(chosen); }, Math.Abs(Bubble.TextSize - size) < 0.01);
                choice.RadioCheck = true;
                text.MenuItems.Add(choice);
            }
            target.MenuItems.Add(text);
            target.MenuItems.Add(Item("Beta Updates", delegate { ToggleBeta(); }, Updater.Branch() == "beta"));
        }

        private static double ClampTextSize(double size)
        {
            return size > 0 ? Math.Max(13, Math.Min(22, size)) : 15;
        }

        private void SetTextSize(int size)
        {
            prefs.Set("textSize", (double)size);
            Bubble.TextSize = ClampTextSize(size);
            bubble.Hide();
            Say("Like this?", 3);
        }

        private string CurrentChatter()
        {
            if (chatterRange[0] >= SilentSeconds) return "Silent";
            for (int i = 1; i < ChatterRanges.Length; i++)
            {
                if (ChatterRanges[i][0] == chatterRange[0] && ChatterRanges[i][1] == chatterRange[1]) return ChatterNames[i];
            }
            return "";  // RUBIN_CHATTER's own range
        }

        private static void ApplyChatter(int index)
        {
            int[] range = ChatterRanges[index];
            chatterRange = range == null ? new[] { SilentSeconds, SilentSeconds } : new[] { range[0], range[1] };
        }

        private void SetChatter(int index)
        {
            ApplyChatter(index);
            prefs.Set("chatter", ChatterNames[index]);
            ScheduleNextLine();
        }

        /// The `channel` file beside rick.exe that the updater reads, then a check.
        private void ToggleBeta()
        {
            bool beta = Updater.Branch() != "beta";
            string file = Path.Combine(Paths.ExeDir, "channel");
            try
            {
                if (beta) File.WriteAllText(file, "beta\n");
                else if (File.Exists(file)) File.Delete(file);
            }
            catch (Exception e)
            {
                Log.Write("beta toggle: " + e.Message);
                Say("Couldn’t change that. Windows said no.", 0);
                return;
            }
            Say(beta ? "Beta updates on. New things arrive a little early." : "Back to regular updates.", 0);
            After(5, delegate { CheckForUpdates(false); });
        }
    }
}
