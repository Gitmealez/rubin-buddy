// Kept thoughts (2.0): Keep This Thought, the Saved thoughts window, a
// thought as a picture on the clipboard, and Save a GIF of Rick.
// keepThought, showSavedThoughts, copyPicture and saveGIF on the Mac.

using System;
using System.Collections.Generic;
using System.Drawing;
using System.Windows.Forms;

namespace Rick
{
    internal sealed partial class Buddy
    {
        private ThoughtsForm thoughtsForm;

        /// His last line (pref lastSaid), as the panel shows it.
        private string LastThought
        {
            get { return prefs.GetString("lastSaid", "") ?? ""; }
        }

        /// Newest first.
        private List<string> Kept()
        {
            return prefs.GetList("keptThoughts");
        }

        private void KeepThought()
        {
            string thought = LastThought;
            if (thought.Length == 0) return;
            List<string> kept = Kept();
            if (!kept.Contains(thought))
            {
                kept.Insert(0, thought);
                prefs.Set("keptThoughts", kept);
            }
            if (!PanelOpen) Say("Kept. It’s in Saved Thoughts.", 4);
            Notice("Saved on this PC.");
            RefreshThoughts();
        }

        private void CopyThoughtPicture()
        {
            string thought = LastThought;
            if (thought.Length == 0) return;
            bool ok = CopyPicture(thought);
            if (!PanelOpen) Say(ok ? "Copied. Paste it wherever you like." : "Couldn’t reach the clipboard.", 4);
        }

        private bool CopyPicture(string text)
        {
            using (Bitmap picture = ThoughtPicture.Render(text, sprites, Pose("idle")))
            {
                bool ok = ThoughtPicture.Copy(picture);
                Notice(ok ? "Picture copied. Paste it wherever you like." : "Couldn’t reach the clipboard.");
                return ok;
            }
        }

        private void ShowSavedThoughts()
        {
            if (thoughtsForm != null && !thoughtsForm.IsDisposed && thoughtsForm.Visible)
            {
                RefreshThoughts();
                WindowLook.Raise(thoughtsForm);
                return;
            }
            ThoughtsForm form = new ThoughtsForm();
            form.ThoughtsView.Theme = Theme.Current();
            form.ThoughtsView.Thoughts = Kept();
            form.Pressed += delegate(string action) { SavedThoughtAction(form, action); };
            form.FormClosed += delegate
            {
                if (thoughtsForm == form) thoughtsForm = null;
                form.BeginInvoke(new MethodInvoker(form.Dispose));
            };
            thoughtsForm = form;
            form.Open(RickCenter());
        }

        private void RefreshThoughts()
        {
            if (thoughtsForm == null || thoughtsForm.IsDisposed) return;
            thoughtsForm.ThoughtsView.Thoughts = Kept();
            thoughtsForm.ThoughtsView.Theme = Theme.Current();
            thoughtsForm.Refit();
        }

        /// "copy:2", "picture:2", "remove:2": the third kept thought.
        private void SavedThoughtAction(ThoughtsForm form, string action)
        {
            int colon = action.IndexOf(':');
            int index;
            if (colon < 0 || !int.TryParse(action.Substring(colon + 1), out index)) return;
            List<string> kept = Kept();
            if (index < 0 || index >= kept.Count) return;
            string verb = action.Substring(0, colon);
            ThoughtsView view = form.ThoughtsView;
            if (verb == "copy" || verb == "picture")
            {
                bool ok = verb == "copy" ? ThoughtPicture.CopyText(kept[index]) : CopyPicture(kept[index]);
                if (!ok) return;
                view.Done = action;
                form.Invalidate();
                After(1.6, delegate
                {
                    if (view.Done != action) return;
                    view.Done = null;
                    if (!form.IsDisposed) form.Invalidate();
                });
            }
            else if (verb == "remove")
            {
                kept.RemoveAt(index);
                prefs.Set("keptThoughts", kept);
                view.Done = null;
                RefreshThoughts();
                if (view.Focused != null && view.Find(view.Focused) == null) view.Focused = null;
                Notice("");
            }
        }

        /// A few seconds of him for sharing, saved where you choose.
        private void SaveGif()
        {
            using (Form owner = new Form())
            using (SaveFileDialog dialog = new SaveFileDialog())
            {
                // An owner in front, so the dialog is too: he never takes the focus himself.
                owner.TopMost = true;
                owner.ShowInTaskbar = false;
                owner.FormBorderStyle = FormBorderStyle.None;
                owner.StartPosition = FormStartPosition.Manual;
                owner.Location = new Point(-32000, -32000);
                owner.Size = new Size(1, 1);
                owner.Show();
                owner.Activate();
                dialog.Title = "Save a GIF of Rick";
                dialog.FileName = "Rick.gif";
                dialog.DefaultExt = "gif";
                dialog.AddExtension = true;
                dialog.Filter = "GIF image (*.gif)|*.gif";
                dialog.OverwritePrompt = true;
                try { dialog.InitialDirectory = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory); }
                catch (Exception) { }
                if (dialog.ShowDialog(owner) != DialogResult.OK) return;
                bool ok;
                try { ok = RickGif.Write(dialog.FileName, sprites, outfit); }
                catch (Exception e)
                {
                    Log.Write("gif: " + e.Message);
                    ok = false;
                }
                Say(ok ? "Saved. Share me around." : "Couldn’t make that one.", 0);
            }
        }
    }
}
