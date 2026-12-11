// The panel side of Rick (2.0): the companion panel from the tray icon and
// "Take me there", plus the hook points App.cs leaves for this side. The
// welcome, kept thoughts and settings live in App.Welcome.cs,
// App.Thoughts.cs and App.Settings.cs. Buddy.swift's presentCompanion,
// refreshPanel, sessionHeadline and performCompanionAction on the Mac.
//
// More panel sections (between the sessions and his thought) and footer
// links: implement AddPanelSections and PanelAction in a file of your own.

using System;
using System.Collections.Generic;
using System.Drawing;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace Rick
{
    internal sealed partial class Buddy
    {
        /// Add PanelSections (and footer Links) to the model; called each refresh.
        partial void AddPanelSections(PanelModel model);
        /// An action from a section or a footer link of yours ("room").
        partial void PanelAction(string action, ref bool handled);

        private bool panelStarted;
        private string panelNotice = "";
        private CompanionForm panelForm;
        private DateTime panelClosedAt = DateTime.MinValue;

        // ------------------------------------------------------------ the hooks

        partial void SecondPanel()
        {
            if (!panelStarted)
            {
                panelStarted = true;
                LoadAcknowledged();
                StartWelcome();
            }
            if (PanelOpen) RefreshPanel();
        }

        partial void TrayLeftClick(ref bool handled)
        {
            handled = true;
            if (PanelOpen)
            {
                panelForm.Close();
                return;
            }
            // The click that just closed it (the panel lost the focus to the
            // taskbar first) shouldn't open it again.
            if ((DateTime.UtcNow - panelClosedAt).TotalMilliseconds < 500) return;
            Point cursor = Cursor.Position;
            OpenPanel(new Rectangle(cursor.X - 8, cursor.Y - 8, 16, 16));
        }

        partial void ClickFirst(ref bool handled)
        {
            if (breathing) return;  // the breath decides what a click means
            if (ClickForNews())
            {
                handled = true;
                return;
            }
            // An agent is waiting on you, and its session said where it runs:
            // a click on him goes there.
            Session top = sessions.Count > 0 ? sessions[0] : null;
            if (top == null || top.Host == null || top.EffectivePhase(UnixNow()) != "waiting") return;
            if (HostApp.Activate(HostApp.WindowOf(top.Host)) != HostApp.Outcome.NotFound) handled = true;
        }

        partial void AddPanelMenu(ContextMenu target)
        {
            string thought = LastThought;
            target.MenuItems.Add(Item("Open Companion", delegate { Later(delegate { OpenPanel(TrayRect()); }); }, false));
            target.MenuItems.Add(Item("What’s New in 2.0", delegate { Later(ShowWelcome); }, false));
            target.MenuItems.Add(Item("Saved Thoughts", delegate { Later(ShowSavedThoughts); }, false));
            MenuItem keep = Item("Keep This Thought", delegate { KeepThought(); }, thought.Length > 0 && Kept().Contains(thought));
            keep.Enabled = thought.Length > 0;
            target.MenuItems.Add(keep);
            MenuItem picture = Item("Copy Thought Picture", delegate { CopyThoughtPicture(); }, false);
            picture.Enabled = thought.Length > 0;
            target.MenuItems.Add(picture);
            target.MenuItems.Add(Item("Save a GIF of Rick…", delegate { Later(SaveGif); }, false));
            target.MenuItems.Add("-");
        }

        // -------------------------------------------------------------- helpers

        /// After the menu that asked has finished closing.
        private void Later(MethodInvoker action)
        {
            try { window.BeginInvoke(action); }
            catch (Exception) { action(); }
        }

        /// The first frame of an animation, in what he's wearing.
        private int[] Pose(string name)
        {
            Animation animation;
            if (!sprites.Animations.TryGetValue(name, out animation) || animation.Frames.Count == 0) return null;
            return animation.Frames[0].Wearing(outfit);
        }

        private Point RickCenter()
        {
            return new Point(x + width / 2, bottom - height / 2);
        }

        /// The line under the panel's footer, until it next opens.
        private void Notice(string text)
        {
            panelNotice = text;
            RefreshPanel();
        }

        private bool SitOn
        {
            get { return sitUntil.HasValue && sitUntil.Value > NowLike(sitUntil.Value); }
        }

        private int SitMinutesLeft
        {
            get { return SitOn ? (int)Math.Ceiling((sitUntil.Value - NowLike(sitUntil.Value)).TotalMinutes) : 0; }
        }

        private static DateTime NowLike(DateTime other)
        {
            return other.Kind == DateTimeKind.Utc ? DateTime.UtcNow : DateTime.Now;
        }

        // ---------------------------------------------------------------- panel

        private bool PanelOpen
        {
            get { return panelForm != null && !panelForm.IsDisposed && panelForm.Visible; }
        }

        private void OpenPanel(Rectangle anchor)
        {
            if (PanelOpen)
            {
                panelForm.Close();
                return;
            }
            if (LastThought.Length == 0) SpeakLine();
            panelNotice = "";
            CompanionForm form = new CompanionForm(sprites);
            form.Pressed += PerformCompanionAction;
            form.FormClosed += delegate
            {
                panelClosedAt = DateTime.UtcNow;
                if (panelForm == form) panelForm = null;
                form.BeginInvoke(new MethodInvoker(form.Dispose));
            };
            panelForm = form;
            form.SetModel(PanelModelNow(), Theme.Current());
            form.Open(anchor);
        }

        private void ClosePanel()
        {
            if (PanelOpen) panelForm.Close();
        }

        private void RefreshPanel()
        {
            if (!PanelOpen) return;
            panelForm.SetModel(PanelModelNow(), Theme.Current());
            panelForm.CheckFocus();
        }

        private PanelModel PanelModelNow()
        {
            double now = UnixNow();
            PanelModel m = new PanelModel();
            string phase = sessions.Count > 0 ? sessions[0].EffectivePhase(now) : null;
            m.Status = SessionHeadline();
            m.StatusPhase = phase;
            m.Pose = Pose(phase == "waiting" ? "look" : phase == "working" ? "think" : "idle");
            m.Version = Paths.Version;
            m.Sessions = new List<Session>(sessions);
            m.Now = now;
            // "Take me there" for the hosts that have a window open right now.
            for (int i = 0; i < Math.Min(PanelView.MaxRows, sessions.Count); i++)
            {
                string host = sessions[i].Host;
                if (host == null || m.HostNames.ContainsKey(host)) continue;
                IntPtr found = HostApp.WindowOf(host);
                if (found != IntPtr.Zero) m.HostNames[host] = HostApp.FriendlyName(host, found);
            }
            m.EmptyHint = codexWired ? "Open a new session after trusting Rick’s hooks in Codex /hooks."
                : claudeWired ? "Open a new Claude Code session to see its status here."
                : "Works on his own. Connect Claude Code or Codex in Settings.";
            m.Thought = LastThought;
            m.ThoughtKept = m.Thought.Length > 0 && Kept().Contains(m.Thought);
            m.Focusing = SitOn;
            m.FocusMinutesLeft = SitMinutesLeft;
            m.Breathing = breathing;
            m.Quiet = InQuietHour;
            m.CanClearReady = sessions.Exists(delegate(Session s) { return s.Phase == "ready"; });
            m.Notice = panelNotice;
            AddPanelSections(m);
            return m;
        }

        /// The panel's status line: who, what, and where.
        private string SessionHeadline()
        {
            double now = UnixNow();
            if (sessions.Count == 0) return SessionTitle();
            Session s = sessions[0];
            int working = sessions.FindAll(delegate(Session x) { return x.EffectivePhase(now) == "working"; }).Count;
            switch (s.EffectivePhase(now))
            {
                case "waiting": return s.AgentName + " needs you in " + s.Project;
                case "working": return working > 1 ? working + " sessions working" : s.AgentName + " is working in " + s.Project;
                case "ready": return s.Project + " is ready for review";
            }
            return SessionTitle();
        }

        private void PerformCompanionAction(string action)
        {
            bool handled = false;
            PanelAction(action, ref handled);
            if (handled)
            {
                RefreshPanel();
                return;
            }
            switch (action)
            {
                case "focus": ToggleSit(); break;
                case "breath": ToggleBreath(); break;
                case "quiet": ToggleQuiet(); break;
                case "keep": KeepThought(); break;
                case "picture": CopyThoughtPicture(); break;
                case "saved": ClosePanel(); ShowSavedThoughts(); return;
                case "whatsnew": ClosePanel(); ShowWelcome(); return;
                case "settings":
                    ClosePanel();
                    Later(ShowMenu);
                    return;
                case "review": ClearReady(); break;
                default:
                    if (action.StartsWith("go:", StringComparison.Ordinal)) TakeMeThere(action.Substring(3));
                    break;
            }
            RefreshPanel();
        }

        /// A session row's button: its app's frontmost window, restored and in front.
        private void TakeMeThere(string id)
        {
            Session session = sessions.Find(delegate(Session s) { return s.Id == id; });
            if (session == null || session.Host == null) return;
            HostApp.Outcome outcome = HostApp.Activate(HostApp.WindowOf(session.Host));
            if (outcome == HostApp.Outcome.Activated) ClosePanel();
            else if (outcome == HostApp.Outcome.Flashed) panelNotice = "It’s flashing on your taskbar.";
            else panelNotice = "Couldn’t find that window. Is it still open?";
        }

        /// "Clear ready": the ready ones you've seen leave the list until they change.
        private void ClearReady()
        {
            foreach (Session s in sessions)
            {
                if (s.Phase == "ready") Session.Acknowledged[s.Id] = s.Updated;
            }
            List<string> saved = new List<string>();
            foreach (KeyValuePair<string, double> pair in Session.Acknowledged)
                saved.Add(pair.Key + "|" + pair.Value.ToString("R", System.Globalization.CultureInfo.InvariantCulture));
            if (saved.Count > 100) saved.RemoveRange(0, saved.Count - 100);
            prefs.Set("reviewed", saved);
            PollSessions();
        }

        private void LoadAcknowledged()
        {
            foreach (string entry in prefs.GetList("reviewed"))
            {
                int bar = entry.LastIndexOf('|');
                double updated;
                if (bar > 0 && double.TryParse(entry.Substring(bar + 1), System.Globalization.NumberStyles.Float,
                        System.Globalization.CultureInfo.InvariantCulture, out updated))
                    Session.Acknowledged[entry.Substring(0, bar)] = updated;
            }
            if (Session.Acknowledged.Count > 0) PollSessions();
        }

        // --------------------------------------------------- where the tray is

        [StructLayout(LayoutKind.Sequential)]
        private struct NOTIFYICONIDENTIFIER
        {
            public int cbSize;
            public IntPtr hWnd;
            public uint uID;
            public Guid guidItem;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct TRAYRECT { public int Left, Top, Right, Bottom; }

        [DllImport("shell32.dll")]
        private static extern int Shell_NotifyIconGetRect(ref NOTIFYICONIDENTIFIER identifier, out TRAYRECT rect);

        /// His tray icon on screen (the panel opens above it); the corner of
        /// the work area if Windows won't say.
        private Rectangle TrayRect()
        {
            try
            {
                FieldInfo idField = typeof(NotifyIcon).GetField("id", BindingFlags.Instance | BindingFlags.NonPublic);
                FieldInfo windowField = typeof(NotifyIcon).GetField("window", BindingFlags.Instance | BindingFlags.NonPublic);
                NativeWindow owner = windowField == null ? null : windowField.GetValue(tray) as NativeWindow;
                if (idField != null && owner != null && owner.Handle != IntPtr.Zero)
                {
                    NOTIFYICONIDENTIFIER identifier = new NOTIFYICONIDENTIFIER();
                    identifier.cbSize = Marshal.SizeOf(typeof(NOTIFYICONIDENTIFIER));
                    identifier.hWnd = owner.Handle;
                    identifier.uID = (uint)(int)idField.GetValue(tray);
                    TRAYRECT r;
                    if (Shell_NotifyIconGetRect(ref identifier, out r) == 0 && r.Right > r.Left)
                        return Rectangle.FromLTRB(r.Left, r.Top, r.Right, r.Bottom);
                }
            }
            catch (Exception) { }
            Rectangle area = Screen.PrimaryScreen.WorkingArea;
            return new Rectangle(area.Right - 24, area.Bottom - 24, 16, 16);
        }
    }
}
