// Welcome and What's New (2.0). New here: the welcome card a moment after he
// appears. Had him before: a wave and "click me", and the next click on him
// opens it; never a window popping up mid-typing after an auto-update. The
// welcome scheduling in Buddy.swift's init, and presentWelcome, on the Mac.

using System;
using System.Collections.Generic;
using System.IO;
using System.Windows.Forms;

namespace Rick
{
    internal sealed partial class Buddy
    {
        /// prefs.json was there before this launch: someone updating, not new.
        private readonly bool hadPrefs = PrefsExisted();
        private bool newsPending;
        private bool welcomeFirstRun;
        private WelcomeForm welcomeForm;

        private static bool PrefsExisted()
        {
            try
            {
                return File.Exists(Path.Combine(Paths.ExeDir, "prefs.json"))
                    || File.Exists(Path.Combine(Paths.StateBase, "prefs.json"));
            }
            catch (Exception)
            {
                return false;
            }
        }

        /// A second after he's up.
        private void StartWelcome()
        {
            // Standing on windows is new: a fresh install starts with it, and
            // anyone who already put him somewhere keeps that spot until they
            // choose it.
            if (!prefs.Has("perch")) prefs.Set("perch", !hadPrefs);
            if (prefs.GetString("welcomeVersion", "") == "2") return;
            prefs.Set("welcomeVersion", "2");
            if (hadPrefs)
            {
                After(9, delegate
                {
                    if (breathing || SitOn) return;
                    newsPending = true;
                    if (!reduceMotion) Request("wave");
                    if (!InQuietHour) Say("I’m 2.0 now. Click me for what’s new.", 9);
                });
            }
            else
            {
                welcomeFirstRun = true;
                After(1.5, ShowWelcome);
            }
        }

        /// The news is waiting: this click opens it.
        private bool ClickForNews()
        {
            if (!newsPending) return false;
            ShowWelcome();
            return true;
        }

        private void ShowWelcome()
        {
            newsPending = false;
            if (welcomeForm != null && !welcomeForm.IsDisposed && welcomeForm.Visible)
            {
                WindowLook.Raise(welcomeForm);
                return;
            }
            RefreshWired();
            WelcomeForm form = new WelcomeForm();
            WelcomeView view = form.WelcomeView;
            view.Theme = Theme.Current();
            view.Sprites = sprites;
            view.Icon = Pose("wave") ?? Pose("idle");
            view.Returning = !welcomeFirstRun;
            welcomeFirstRun = false;
            view.Choices = WelcomeChoices(Paths.IsManagedInstall);
            view.IsOn = WelcomeState;
            form.Pressed += delegate(string action)
            {
                if (action == "done")
                {
                    form.Close();
                    return;
                }
                SetWelcome(action, !WelcomeState(action));
                if (!form.IsDisposed) form.Invalidate();
            };
            form.FormClosed += delegate
            {
                if (welcomeForm == form) welcomeForm = null;
                form.BeginInvoke(new MethodInvoker(form.Dispose));
            };
            welcomeForm = form;
            form.Open(RickCenter());
            if (!reduceMotion && !breathing && !SitOn) Request("wave");
        }

        /// Follow Claude Code / Codex only where they're installed or already
        /// wired; Start with Windows only for an installed copy.
        private static List<WelcomeChoice> WelcomeChoices(bool installed)
        {
            List<WelcomeChoice> choices = new List<WelcomeChoice>();
            string home = Paths.UserProfile ?? "";
            if (HookWiring.IsWired("claude") || Directory.Exists(Path.Combine(home, ".claude")))
                choices.Add(new WelcomeChoice("claude", "Follow Claude Code", "Status, helpers and knocks. Never your prompts or code."));
            if (HookWiring.IsWired("codex") || Directory.Exists(Path.Combine(home, ".codex")))
                choices.Add(new WelcomeChoice("codex", "Follow Codex", "Then trust his hooks in Codex /hooks."));
            choices.Add(new WelcomeChoice("perch", "Stand on your window", ""));
            choices.Add(new WelcomeChoice("groove", "Headphones when music plays", ""));
            if (installed) choices.Add(new WelcomeChoice("login", "Start with Windows", ""));
            return choices;
        }

        private bool WelcomeState(string id)
        {
            switch (id)
            {
                case "claude": return claudeWired;
                case "codex": return codexWired;
                case "perch": return prefs.GetBool("perch", false);
                case "groove": return prefs.GetBool("groove", true);
                case "login": return StartupEnabled;
            }
            return false;
        }

        /// The same switches as the menu: nothing here is its own setting.
        private void SetWelcome(string id, bool on)
        {
            if (WelcomeState(id) == on) return;
            switch (id)
            {
                case "claude": ToggleFollow("claude"); break;
                case "codex": ToggleFollow("codex"); break;
                case "perch": prefs.Set("perch", on); break;
                case "groove": prefs.Set("groove", on); break;
                case "login": ToggleStartup(); break;
            }
            RefreshWired();
        }
    }
}
