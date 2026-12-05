// His preferences: a small JSON file in the install folder (prefs.json), so
// uninstalling removes them with everything else and a test install in a temp
// folder never touches a real one. Falls back to the state folder if the
// install folder isn't writable.

using System;
using System.Collections.Generic;
using System.IO;
using System.Text;

namespace Rick
{
    internal sealed class Prefs
    {
        private readonly string path;
        private readonly JObject data;
        private readonly bool readOnly;

        public Prefs(bool readOnly)
        {
            this.readOnly = readOnly;
            path = Path.Combine(Paths.ExeDir, "prefs.json");
            if (!File.Exists(path) && !CanWrite(Paths.ExeDir))
                path = Path.Combine(Paths.StateBase, "prefs.json");
            data = Load(path);
        }

        private static bool CanWrite(string dir)
        {
            try
            {
                string probe = Path.Combine(dir, ".write-test-" + Guid.NewGuid().ToString("N").Substring(0, 6));
                File.WriteAllText(probe, "");
                File.Delete(probe);
                return true;
            }
            catch (Exception)
            {
                return false;
            }
        }

        private static JObject Load(string file)
        {
            try
            {
                if (File.Exists(file))
                {
                    JObject loaded = Json.Parse(File.ReadAllText(file, Encoding.UTF8)) as JObject;
                    if (loaded != null) return loaded;
                }
            }
            catch (Exception) { }
            return new JObject();
        }

        public string GetString(string key, string fallback)
        {
            string value = data.GetString(key);
            return value ?? fallback;
        }

        public double GetDouble(string key, double fallback)
        {
            double value;
            return data.TryGetNumber(key, out value) ? value : fallback;
        }

        public bool GetBool(string key, bool fallback)
        {
            object value = data.Get(key);
            return value is bool ? (bool)value : fallback;
        }

        public bool Has(string key) { return data.Has(key); }

        public List<string> GetList(string key)
        {
            List<string> result = new List<string>();
            List<object> list = data.Get(key) as List<object>;
            if (list == null) return result;
            foreach (object item in list)
            {
                string s = item as string;
                if (s != null) result.Add(s);
            }
            return result;
        }

        public void Set(string key, string value) { data.Set(key, value); Save(); }
        public void Set(string key, bool value) { data.Set(key, value); Save(); }
        public void Set(string key, double value) { data.Set(key, new JNumber(value)); Save(); }

        public void Set(string key, List<string> value)
        {
            data.Set(key, new List<object>(value.ToArray()));
            Save();
        }

        public void Remove(string key) { data.Remove(key); Save(); }

        private void Save()
        {
            if (readOnly) return;
            try
            {
                Directory.CreateDirectory(Path.GetDirectoryName(path));
                string temp = path + ".tmp";
                File.WriteAllText(temp, Json.Write(data, true, false) + "\n", new UTF8Encoding(false));
                if (!Native.ReplaceFile(temp, path)) File.Delete(temp);
            }
            catch (Exception e)
            {
                Log.Write("prefs: " + e.Message);
            }
        }
    }

    /// Errors only (and everything with RUBIN_DEBUG=1), in rick.log next to
    /// his session records. Never anything about what you're working on.
    internal static class Log
    {
        public static bool Debug = Environment.GetEnvironmentVariable("RUBIN_DEBUG") == "1";

        public static void Write(string message)
        {
            try
            {
                string dir = Paths.StateBase;
                Directory.CreateDirectory(dir);
                string file = Path.Combine(dir, "rick.log");
                FileInfo info = new FileInfo(file);
                if (info.Exists && info.Length > 256 * 1024) File.Delete(file);
                File.AppendAllText(file, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + " " + message + Environment.NewLine);
            }
            catch (Exception) { }
        }

        public static void Verbose(string message)
        {
            if (Debug) Write(message);
        }
    }
}
