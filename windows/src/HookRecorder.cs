// rick.exe --hook <Event> [claude|codex]
//
// The Windows twin of session-event.py: same record, same privacy rules. It
// keeps only a hashed session ID, the project folder's name, the phase, when
// commands last failed and recovered, how many subagents are running (as
// hashes of their IDs), a short history of phase changes, and the file name
// of the app the session runs in (WindowsTerminal.exe, Code.exe).
//
// Never reads transcripts, never saves prompts, tool input or paths, never
// touches the network, never prints, always exits 0.

using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using System.Threading;

namespace Rick
{
    internal static class HookRecorder
    {
        private const int MaxPayload = 4 * 1024 * 1024;
        private const int MaxAgents = 20;
        private const int MaxTimeline = 48;

        private static readonly Dictionary<string, string> Phases = new Dictionary<string, string>
        {
            { "SessionStart", "idle" },
            { "UserPromptSubmit", "working" },
            { "PreToolUse", "working" },
            { "PostToolUse", "working" },
            { "PostToolUseFailure", "working" },
            { "Notification", "waiting" },
            { "Stop", "ready" },
            { "SessionEnd", "ended" },
            { "PermissionRequest", "waiting" },
            { "Interrupt", "idle" },
        };

        public static void Run(string[] args)
        {
            try
            {
                double started = Now();
                if (args.Length < 2) return;
                string evt = args[1];
                string provider = args.Length > 2 ? args[2] : "claude";
                if (!Console.IsInputRedirected) return;  // nobody is piping a payload
                string text = ReadStdin();
                if (text == null) return;
                JObject payload = Json.Parse(text) as JObject;
                if (payload == null) return;
                Record(Paths.StateBase, evt, payload, started, provider);
            }
            catch (Exception)
            {
                // A malformed or oversized hook must have no effect on anything.
            }
        }

        public static double Now()
        {
            return (DateTime.UtcNow - new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc)).Ticks / 1e7;
        }

        private static string ReadStdin()
        {
            using (Stream input = Console.OpenStandardInput())
            using (MemoryStream buffer = new MemoryStream())
            {
                byte[] chunk = new byte[65536];
                int n;
                while ((n = input.Read(chunk, 0, chunk.Length)) > 0)
                {
                    buffer.Write(chunk, 0, n);
                    if (buffer.Length > MaxPayload) return null;
                }
                // Strict, like Python's decoder: invalid UTF-8 is not a payload.
                return new UTF8Encoding(false, true).GetString(buffer.GetBuffer(), 0, (int)buffer.Length);
            }
        }

        public static void Record(string directory, string evt, JObject payload, double timestamp, string provider)
        {
            string identity = payload.GetString("session_id");
            if (string.IsNullOrEmpty(identity)) return;
            bool subagent = evt == "SubagentStart" || evt == "SubagentStop";
            if (!subagent && !Phases.ContainsKey(evt)) return;
            string notification = payload.GetString("notification_type");
            if (evt == "Notification" && notification != "permission_prompt" && notification != "idle_prompt") return;
            if (provider != "claude" && provider != "codex") return;
            string agent = null;
            if (subagent)
            {
                string agentId = payload.GetString("agent_id");
                if (string.IsNullOrEmpty(agentId)) return;
                agent = Hash.Sha256Hex(agentId).Substring(0, 12);
            }

            string key = Hash.Sha256Hex(provider + ":" + identity).Substring(0, 24);
            string target = Path.Combine(directory, "sessions");
            Directory.CreateDirectory(target);
            string path = Path.Combine(target, key + ".json");

            // Per-session lock: one project's completion must never erase another's wait.
            using (FileStream gate = Lock(Path.Combine(target, key + ".lock")))
            {
                if (gate == null) return;
                JObject previous = ReadRecord(path);
                double previousUpdated;
                previous.TryGetNumber("updated", out previousUpdated);
                if (previousUpdated > timestamp) return;

                string phase, detail, eventName;
                if (subagent)
                {
                    // Helpers coming and going is not a change of phase.
                    phase = previous.GetString("phase") ?? "working";
                    detail = previous.GetString("detail") ?? DetailFor(phase, null, evt);
                    eventName = previous.GetString("event") ?? evt;
                }
                else
                {
                    phase = Phases[evt];
                    detail = DetailFor(phase, notification, evt);
                    eventName = evt;
                }

                JObject data = new JObject();
                data.Set("id", key);
                data.Set("project", Folder(payload.Get("cwd")));
                data.Set("phase", phase);
                data.Set("detail", detail);
                data.Set("updated", new JNumber(timestamp));
                data.Set("event", eventName);
                data.Set("provider", provider);

                // Failure bookkeeping, for his reactions: when a command last
                // failed, and when one last worked after failing. Times only.
                JNumber oldFails = previous.Get("fails") as JNumber;
                long fails = 0;
                if (oldFails != null && oldFails.IsInteger) long.TryParse(oldFails.Raw, out fails);
                foreach (string field in new[] { "failedAt", "recoveredAt" })
                {
                    JNumber when = previous.Get(field) as JNumber;
                    if (when != null) data.Set(field, when);
                }
                if (evt == "PostToolUseFailure")
                {
                    fails += 1;
                    data.Set("failedAt", new JNumber(timestamp));
                }
                else if (evt == "PostToolUse" && fails != 0)
                {
                    fails = 0;
                    data.Set("recoveredAt", new JNumber(timestamp));
                }
                else if (evt == "UserPromptSubmit" || evt == "Stop" || evt == "SessionStart" || evt == "SessionEnd")
                {
                    fails = 0;
                }
                data.Set("fails", new JNumber(fails));

                // Subagents running right now, as short hashes of their IDs:
                // SubagentStart also fires on resume and per teammate message,
                // so a bare counter would drift upward.
                List<object> agents = new List<object>();
                List<object> oldAgents = previous.Get("agents") as List<object>;
                if (oldAgents != null)
                {
                    foreach (object item in oldAgents)
                    {
                        string hash = item as string;
                        if (hash != null && !agents.Contains(hash)) agents.Add(hash);
                    }
                }
                if (evt == "SessionStart" || evt == "SessionEnd") agents.Clear();
                if (evt == "SubagentStart" && !agents.Contains(agent)) agents.Add(agent);
                if (evt == "SubagentStop") agents.Remove(agent);
                while (agents.Count > MaxAgents) agents.RemoveAt(0);
                data.Set("helpers", new JNumber(agents.Count));
                data.Set("agents", agents);

                // When the phase changed, newest last, for anyone drawing a day.
                List<object> timeline = new List<object>();
                List<object> oldTimeline = previous.Get("timeline") as List<object>;
                if (oldTimeline != null)
                {
                    foreach (object item in oldTimeline)
                    {
                        List<object> pair = item as List<object>;
                        if (pair != null && pair.Count == 2 && pair[0] is JNumber && pair[1] is string) timeline.Add(pair);
                    }
                }
                string lastPhase = timeline.Count == 0 ? null : (string)((List<object>)timeline[timeline.Count - 1])[1];
                if (lastPhase != phase) timeline.Add(new List<object> { new JNumber(timestamp), phase });
                while (timeline.Count > MaxTimeline) timeline.RemoveAt(0);
                data.Set("timeline", timeline);

                // The app it runs in, for "Take me there": looked up when a
                // session starts or takes a prompt (or when we don't know
                // yet), otherwise kept. Only the exe's file name.
                string host = null;
                if (evt == "SessionStart" || evt == "UserPromptSubmit" || !previous.Has("host")) host = HostApp.Find();
                if (host == null) host = Session.ValidHost(previous.GetString("host"));
                if (host != null) data.Set("host", host);

                string temp = Path.Combine(target, key + Guid.NewGuid().ToString("N").Substring(0, 8) + ".tmp");
                try
                {
                    File.WriteAllText(temp, Json.Write(data, false, true), new UTF8Encoding(false));
                    Native.ReplaceFile(temp, path);
                }
                finally
                {
                    if (File.Exists(temp)) File.Delete(temp);
                }
            }
        }

        private static string DetailFor(string phase, string notification, string evt)
        {
            switch (phase)
            {
                case "waiting":
                    return notification == "permission_prompt" || evt == "PermissionRequest"
                        ? "Permission requested" : "Waiting for your input";
                case "working": return "Working";
                case "ready": return "Ready for your review";
                case "idle": return "Connected";
                case "ended": return "Session ended";
            }
            return "Working";
        }

        /// Path(cwd).name, printable characters only, at most 60.
        private static string Folder(object cwd)
        {
            string path = cwd as string;
            if (path == null) return "Claude Code";
            string trimmed = path.TrimEnd('\\', '/');
            int cut = Math.Max(trimmed.LastIndexOf('\\'), trimmed.LastIndexOf('/'));
            string name = cut >= 0 ? trimmed.Substring(cut + 1) : trimmed;
            if (cut < 0 && name.Length == 2 && name[1] == ':') name = "";  // a bare drive
            StringBuilder sb = new StringBuilder();
            int kept = 0;
            for (int i = 0; i < name.Length && kept < 60; i++)
            {
                int width = char.IsSurrogatePair(name, i) ? 2 : 1;
                if (IsPrintable(name, i))
                {
                    sb.Append(name, i, width);
                    kept++;
                }
                i += width - 1;
            }
            return sb.Length == 0 ? "Claude Code" : sb.ToString();
        }

        /// Python's str.isprintable(), one code point at a time.
        private static bool IsPrintable(string s, int index)
        {
            if (s[index] == ' ') return true;
            switch (CharUnicodeInfo.GetUnicodeCategory(s, index))
            {
                case UnicodeCategory.Control:
                case UnicodeCategory.Format:
                case UnicodeCategory.Surrogate:
                case UnicodeCategory.PrivateUse:
                case UnicodeCategory.OtherNotAssigned:
                case UnicodeCategory.LineSeparator:
                case UnicodeCategory.ParagraphSeparator:
                case UnicodeCategory.SpaceSeparator:
                    return false;
            }
            return true;
        }

        private static FileStream Lock(string path)
        {
            for (int i = 0; i < 300; i++)
            {
                try
                {
                    return new FileStream(path, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
                }
                catch (IOException)
                {
                    Thread.Sleep(5);
                }
            }
            return null;
        }

        private static JObject ReadRecord(string path)
        {
            try
            {
                if (!File.Exists(path)) return new JObject();
                string text;
                using (FileStream stream = new FileStream(path, FileMode.Open, FileAccess.Read,
                    FileShare.ReadWrite | FileShare.Delete))
                using (StreamReader reader = new StreamReader(stream, Encoding.UTF8))
                {
                    text = reader.ReadToEnd();
                }
                return (Json.Parse(text) as JObject) ?? new JObject();
            }
            catch (Exception)
            {
                return new JObject();
            }
        }
    }
}
