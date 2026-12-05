// rick.exe --hooks add|remove|status [--codex]
//
// Merges Rick's entries into %USERPROFILE%\.claude\settings.json (or
// %USERPROFILE%\.codex\hooks.json), preserving everything else. Idempotent.
// One backup of the pre-Rick file, written only the first time it changes:
// the scariest thing a pet can do is rewrite your agent config.
//
// Claude Code entries use exec form (command + args, no shell): Claude Code
// spawns rick.exe directly, so there is no Git Bash vs PowerShell quoting to
// get right, and a space in the user's profile path is harmless. Ours are the
// entries whose command is a rick.exe and whose args are exactly
// ["--hook", <Event>, "claude"|"codex"].
//
// Codex hooks take a single command string, so those get a shell form that
// parses the same in cmd, PowerShell and Git Bash, ending in "# rubin-buddy".

using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;

namespace Rick
{
    internal sealed class WiringResult
    {
        public bool Ok;
        public int Changed;
        public string Message = "";
        public string SettingsPath = "";
    }

    internal static class HookWiring
    {
        public const string Marker = "rubin-buddy";

        // hooks.sh's Claude mapping, plus PermissionRequest (it fires the moment a
        // permission dialog is about to show; Notification waits ~6 s) and the
        // subagent pair.
        private static readonly string[] ClaudeEvents =
        {
            "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure",
            "Notification", "Stop", "SessionEnd", "PermissionRequest", "SubagentStart", "SubagentStop",
        };

        // hooks.sh's Codex mapping.
        private static readonly string[] CodexEvents =
        {
            "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "Stop", "SessionEnd",
            "PermissionRequest", "Interrupt",
        };

        private static readonly Regex ShellSignature = new Regex(
            "^(\"?)[^\"]*rick\\.exe\\1 --hook [A-Za-z]+ (claude|codex) +# " + Marker + "$",
            RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

        public static int Cli(string[] args)
        {
            string mode = "add";
            string provider = "claude";
            for (int i = 1; i < args.Length; i++)
            {
                if (args[i] == "--codex") provider = "codex";
                else if (args[i] == "--remove" || args[i] == "remove") mode = "remove";
                else if (args[i] == "add" || args[i] == "status") mode = args[i];
            }

            if (mode == "status")
            {
                bool wired = IsWired(provider);
                Rick.Cli.WriteLine(wired ? "wired" : "not wired");
                return wired ? 0 : 1;
            }

            WiringResult result = Apply(provider, mode == "add", Paths.ExePath);
            Rick.Cli.WriteLine(result.Message);
            return result.Ok ? 0 : 1;
        }

        public static string SettingsPath(string provider)
        {
            string fromEnv = Environment.GetEnvironmentVariable("RUBIN_HOOKS_SETTINGS");
            if (!string.IsNullOrEmpty(fromEnv)) return Path.GetFullPath(fromEnv);
            return provider == "codex"
                ? Path.Combine(Paths.UserProfile, ".codex", "hooks.json")
                : Path.Combine(Paths.UserProfile, ".claude", "settings.json");
        }

        private static string MarkerDir
        {
            get
            {
                string fromEnv = Environment.GetEnvironmentVariable("RUBIN_HOOKS_MARKER_DIR");
                return string.IsNullOrEmpty(fromEnv) ? Paths.ExeDir : fromEnv;
            }
        }

        /// One hook entry (not a whole group) that Rick wrote. Matched by exact
        /// shape: a user's own hook that merely mentions rick or rubin-buddy is
        /// never claimed.
        public static bool IsOurs(object entry)
        {
            JObject hook = entry as JObject;
            if (hook == null) return false;
            string command = hook.GetString("command");
            if (command == null) return false;
            List<object> args = hook.Get("args") as List<object>;
            if (args != null)
            {
                return IsRickExe(command) && args.Count == 3 && (args[0] as string) == "--hook"
                    && args[1] is string && ((args[2] as string) == "claude" || (args[2] as string) == "codex");
            }
            return ShellSignature.IsMatch(command.TrimEnd());
        }

        private static bool IsRickExe(string command)
        {
            try
            {
                string name = Path.GetFileName(command.Trim().Trim('"').Replace('/', '\\'));
                return string.Equals(name, "rick.exe", StringComparison.OrdinalIgnoreCase);
            }
            catch (Exception)
            {
                return false;
            }
        }

        public static bool IsWired(string provider)
        {
            try
            {
                string path = SettingsPath(provider);
                if (!File.Exists(path)) return false;
                JObject root = Json.Parse(ReadText(path)) as JObject;
                JObject hooks = root == null ? null : root.Get("hooks") as JObject;
                if (hooks == null) return false;
                foreach (string evt in hooks.Keys)
                {
                    List<object> groups = hooks.Get(evt) as List<object>;
                    if (groups == null) continue;
                    foreach (object group in groups)
                    {
                        JObject g = group as JObject;
                        List<object> entries = g == null ? null : g.Get("hooks") as List<object>;
                        if (entries == null) continue;
                        foreach (object entry in entries)
                        {
                            if (IsOurs(entry)) return true;
                        }
                    }
                }
            }
            catch (Exception) { }
            return false;
        }

        private static string ReadText(string path)
        {
            string text = File.ReadAllText(path, Encoding.UTF8);
            if (text.Length > 0 && text[0] == '\uFEFF') text = text.Substring(1);
            return text;
        }

        private static JObject Entry(string provider, string evt, string exePath)
        {
            JObject hook = new JObject();
            hook.Set("type", "command");
            if (provider == "codex")
            {
                hook.Set("command", ShellCommand(exePath) + " --hook " + evt + " codex  # " + Marker);
            }
            else
            {
                hook.Set("command", exePath);
                hook.Set("args", new List<object> { "--hook", evt, provider });
            }
            // async so Rick is never the reason a hook is slow; rick.exe exits 0
            // unconditionally so he's never why one fails.
            hook.Set("async", true);
            hook.Set("timeout", new JNumber(2));
            return hook;
        }

        /// The exe path for a shell command line that cmd, PowerShell and Git
        /// Bash all read the same way: unquoted, forward slashes, and only
        /// characters none of them treat specially. A profile folder with a
        /// space in it falls back to its 8.3 short name.
        public static string ShellCommand(string exePath)
        {
            Regex safe = new Regex("^[A-Za-z]:[A-Za-z0-9_.:/~-]*$");
            string slashed = exePath.Replace('\\', '/');
            if (safe.IsMatch(slashed)) return slashed;
            StringBuilder shortPath = new StringBuilder(1024);
            if (Native.GetShortPathName(exePath, shortPath, shortPath.Capacity) > 0)
            {
                string shortSlashed = shortPath.ToString().Replace('\\', '/');
                if (safe.IsMatch(shortSlashed)) return shortSlashed;
            }
            return "\"" + exePath + "\"";  // cmd and Git Bash still read this
        }

        public static WiringResult Apply(string provider, bool add, string exePath)
        {
            WiringResult result = new WiringResult();
            string path = SettingsPath(provider);
            result.SettingsPath = path;
            try
            {
                if (!add && !File.Exists(path))
                {
                    result.Ok = true;
                    result.Message = "  Nothing to remove; " + path + " doesn't exist.";
                    WriteMarkers(provider, add);
                    return result;
                }
                if (add)
                {
                    Directory.CreateDirectory(Path.GetDirectoryName(path));
                    if (!File.Exists(path)) File.WriteAllText(path, "{}\n", new UTF8Encoding(false));
                }

                JObject root;
                try
                {
                    string text = ReadText(path).Trim();
                    object parsed = Json.Parse(text.Length == 0 ? "{}" : text);
                    root = parsed as JObject;
                    if (root == null)
                    {
                        result.Message = path + " is not a JSON object; leaving it alone.";
                        return result;
                    }
                }
                catch (Exception e)
                {
                    result.Message = "Could not read " + path + ": " + e.Message;
                    return result;
                }

                if (!root.Has("hooks")) root.Set("hooks", new JObject());
                JObject hooks = root.Get("hooks") as JObject;
                if (hooks == null)
                {
                    result.Message = "Unexpected hooks shape in " + path + "; leaving the file alone.";
                    return result;
                }

                StringBuilder notes = new StringBuilder();
                string[] events = provider == "codex" ? CodexEvents : ClaudeEvents;
                // Also sweep events Rick no longer registers, so an update that
                // drops one doesn't strand an old entry.
                List<string> sweep = new List<string>(events);
                foreach (string evt in new List<string>(hooks.Keys))
                {
                    if (!sweep.Contains(evt)) sweep.Add(evt);
                }

                foreach (string evt in sweep)
                {
                    bool ours = Array.IndexOf(events, evt) >= 0;
                    if (!hooks.Has(evt))
                    {
                        if (!ours || !add) continue;
                        hooks.Set(evt, new List<object>());
                    }
                    List<object> groups = hooks.Get(evt) as List<object>;
                    if (groups == null)
                    {
                        if (ours) notes.Append("  skipped " + evt + ": unexpected shape\n");
                        continue;
                    }
                    List<object> kept = WithoutOurs(groups);
                    if (add && ours)
                    {
                        JObject group = new JObject();
                        if (evt == "Notification") group.Set("matcher", "permission_prompt|idle_prompt");
                        group.Set("hooks", new List<object> { Entry(provider, evt, exePath) });
                        kept.Add(group);
                    }
                    bool same = Json.DeepEquals(kept, groups);
                    if (!same) result.Changed++;
                    if (!ours && same) continue;  // nothing of his there: hands off
                    if (kept.Count > 0) hooks.Set(evt, kept);
                    else hooks.Remove(evt);
                }
                if (hooks.Count == 0) root.Remove("hooks");

                if (result.Changed > 0)
                {
                    string backup = path + ".rubin-bak";
                    if (!File.Exists(backup))
                    {
                        File.Copy(path, backup);
                        notes.Append("  (original backed up to " + backup + ")\n");
                    }
                    string temp = path + ".tmp";
                    File.WriteAllText(temp, Json.Write(root, true, false) + "\n", new UTF8Encoding(false));
                    if (!Native.ReplaceFile(temp, path))
                    {
                        try { File.Delete(temp); }
                        catch (Exception) { }
                        result.Message = "Could not write " + path + "; it was left as it was.";
                        return result;
                    }
                }

                WriteMarkers(provider, add);
                string agent = provider == "codex" ? "Codex" : "Claude Code";
                notes.Append("  " + (add ? "Wired " : "Removed ") + result.Changed + " hook event(s) in " + path + "\n");
                if (add)
                {
                    notes.Append("\n  Rick now follows " + agent + ". Open a new session to see it.\n");
                    if (provider == "codex")
                        notes.Append("  In Codex, review and trust Rick's hooks via /hooks before they can run.\n");
                }
                else
                {
                    notes.Append("\n  Rick no longer follows " + agent + ".\n");
                }
                result.Ok = true;
                result.Message = notes.ToString().TrimEnd('\n');
            }
            catch (Exception e)
            {
                result.Message = "Could not update " + path + ": " + e.Message;
            }
            return result;
        }

        /// Strip OUR entries; keep everyone else's, even when they share a group.
        private static List<object> WithoutOurs(List<object> groups)
        {
            List<object> kept = new List<object>();
            foreach (object group in groups)
            {
                JObject g = group as JObject;
                List<object> entries = g == null ? null : g.Get("hooks") as List<object>;
                if (entries == null)
                {
                    kept.Add(group);
                    continue;
                }
                List<object> theirs = new List<object>();
                foreach (object entry in entries)
                {
                    if (!IsOurs(entry)) theirs.Add(entry);
                }
                if (theirs.Count > 0 || entries.Count == 0)
                {
                    JObject copy = g.Copy();
                    copy.Set("hooks", theirs);
                    kept.Add(copy);
                }
            }
            return kept;
        }

        /// Removing by hand is a "no" too: future installers must not re-ask.
        private static void WriteMarkers(string provider, bool add)
        {
            try
            {
                string dir = MarkerDir;
                string[] names = provider == "claude"
                    ? new[] { ".hooks-claude-declined", ".hooks-declined" }
                    : new[] { ".hooks-" + provider + "-declined" };
                foreach (string name in names)
                {
                    string marker = Path.Combine(dir, name);
                    if (add) { if (File.Exists(marker)) File.Delete(marker); }
                    else if (Directory.Exists(dir)) File.WriteAllText(marker, "");
                }
            }
            catch (Exception) { }
        }
    }
}
