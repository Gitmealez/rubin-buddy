// Checks the repo's VERSION and reinstalls when it's newer.
//
// Pinned to one repo and one file over HTTPS. The heavy lifting is in
// install.ps1, which builds from source and only replaces the running copy
// once the build succeeds, so a broken commit upstream can't leave you with a
// Rick that won't start.

using System;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Cache;
using System.Text;

namespace Rick
{
    internal static class Updater
    {
        public const string Repo = "Gitmealez/rubin-buddy";
        public const string InstallerUrl = "https://rick-buddy.netlify.app/install.ps1";

        /// "beta" in a `channel` file beside rick.exe follows the beta branch.
        public static string Branch()
        {
            try
            {
                string file = Path.Combine(Paths.ExeDir, "channel");
                if (File.Exists(file) && File.ReadAllText(file).Trim().Equals("beta", StringComparison.OrdinalIgnoreCase))
                    return "beta";
            }
            catch (Exception) { }
            return "main";
        }

        /// Numeric compare, so 1.10.0 correctly beats 1.9.0.
        public static bool IsNewer(string remote, string local)
        {
            int[] r = Parts(remote), l = Parts(local);
            for (int i = 0; i < Math.Max(r.Length, l.Length); i++)
            {
                int a = i < r.Length ? r[i] : 0;
                int b = i < l.Length ? l[i] : 0;
                if (a != b) return a > b;
            }
            return false;
        }

        private static int[] Parts(string version)
        {
            string[] pieces = version.Split('.');
            int[] numbers = new int[pieces.Length];
            for (int i = 0; i < pieces.Length; i++)
            {
                StringBuilder digits = new StringBuilder();
                foreach (char c in pieces[i]) if (c >= '0' && c <= '9') digits.Append(c);
                int n;
                numbers[i] = int.TryParse(digits.ToString(), out n) ? n : 0;
            }
            return numbers;
        }

        private static void UseModernTls()
        {
            try { ServicePointManager.SecurityProtocol |= (SecurityProtocolType)3072; }  // TLS 1.2
            catch (Exception) { }
        }

        /// The contents API first: raw.githubusercontent.com serves a cached copy
        /// for about five minutes, which makes "Check for Updates" report the old
        /// version right after a release. Raw is the fallback.
        public static string FetchLatest(string branch)
        {
            UseModernTls();
            string viaApi = Fetch("https://api.github.com/repos/" + Repo + "/contents/VERSION?ref=" + branch, true);
            if (viaApi != null) return viaApi;
            return Fetch("https://raw.githubusercontent.com/" + Repo + "/" + branch + "/VERSION", false);
        }

        private static string Fetch(string url, bool api)
        {
            try
            {
                HttpWebRequest request = (HttpWebRequest)WebRequest.Create(url);
                request.Timeout = 15000;
                request.ReadWriteTimeout = 15000;
                request.UserAgent = "rick-buddy-windows";
                request.CachePolicy = new RequestCachePolicy(RequestCacheLevel.NoCacheNoStore);
                if (api) request.Accept = "application/vnd.github.raw";
                using (HttpWebResponse response = (HttpWebResponse)request.GetResponse())
                {
                    if (response.StatusCode != HttpStatusCode.OK) return null;
                    using (StreamReader reader = new StreamReader(response.GetResponseStream(), Encoding.UTF8))
                    {
                        char[] buffer = new char[64];
                        int n = reader.Read(buffer, 0, buffer.Length);
                        string text = new string(buffer, 0, Math.Max(0, n)).Trim();
                        if (text.Length == 0 || text.Length > 32 || !char.IsDigit(text[0])) return null;
                        return text;
                    }
                }
            }
            catch (Exception)
            {
                return null;
            }
        }

        static byte[] DownloadInstaller(string url)
        {
            HttpWebRequest request = (HttpWebRequest)WebRequest.Create(url);
            request.Timeout = 30000;
            request.ReadWriteTimeout = 30000;
            request.UserAgent = "rick-buddy-windows";
            request.CachePolicy = new RequestCachePolicy(RequestCacheLevel.NoCacheNoStore);
            byte[] body;
            using (HttpWebResponse response = (HttpWebResponse)request.GetResponse())
            using (Stream stream = response.GetResponseStream())
            using (MemoryStream memory = new MemoryStream())
            {
                if (response.StatusCode != HttpStatusCode.OK) throw new WebException("HTTP " + (int)response.StatusCode);
                stream.CopyTo(memory);
                body = memory.ToArray();
            }
            string script = Encoding.UTF8.GetString(body);
            if (body.Length < 200 || body.Length > 2 * 1024 * 1024 || script.IndexOf("function", StringComparison.Ordinal) < 0)
                throw new InvalidDataException("that doesn't look like the installer");
            return body;
        }

        /// Downloads install.ps1 to a temp file (never piped: a dropped
        /// connection must not run half a script) and runs it hidden and
        /// headless. Success replaces and restarts this very process; the
        /// returned process exiting non-zero means the update failed.
        public static Process RunInstaller(string branch, out string error)
        {
            error = null;
            UseModernTls();
            string temp = Path.Combine(Path.GetTempPath(),
                "rick-install-" + Process.GetCurrentProcess().Id + "-" + Environment.TickCount + ".ps1");
            try
            {
                // The website first; GitHub when the website is down or stale
                // enough not to have it. Same file either way.
                string[] urls = new string[] {
                    InstallerUrl,
                    "https://raw.githubusercontent.com/" + Repo + "/" + branch + "/windows/install.ps1" };
                byte[] body = null;
                Exception last = null;
                foreach (string url in urls)
                {
                    try { body = DownloadInstaller(url); break; }
                    catch (Exception e) { last = e; Log.Write("update download from " + url + ": " + e.Message); }
                }
                if (body == null) throw last ?? new WebException("no installer");
                File.WriteAllBytes(temp, body);
            }
            catch (Exception e)
            {
                error = "Couldn't download the update.";
                Log.Write("update download: " + e.Message);
                try { File.Delete(temp); }
                catch (Exception) { }
                return null;
            }

            try
            {
                ProcessStartInfo info = new ProcessStartInfo(PowerShellPath(),
                    "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + temp + "\"");
                info.UseShellExecute = false;
                info.CreateNoWindow = true;
                info.WorkingDirectory = Path.GetTempPath();
                info.EnvironmentVariables["RUBIN_AUTO"] = "1";
                info.EnvironmentVariables["RUBIN_BRANCH"] = branch;
                info.EnvironmentVariables["RUBIN_HOME"] = Paths.ExeDir;
                info.EnvironmentVariables.Remove("RUBIN_SOURCE");
                info.EnvironmentVariables.Remove("RUBIN_NO_STARTUP");
                Process process = Process.Start(info);
                process.EnableRaisingEvents = true;
                return process;
            }
            catch (Exception e)
            {
                error = "Couldn't start the update.";
                Log.Write("update start: " + e.Message);
                return null;
            }
        }

        /// rick.exe --check-update: what the six-hourly check would conclude,
        /// without installing anything.
        public static int Cli()
        {
            string branch = Branch();
            string remote = FetchLatest(branch);
            if (remote == null)
            {
                Rick.Cli.WriteLine("Couldn't reach the update server (branch " + branch + ").");
                return 1;
            }
            bool newer = IsNewer(remote, Paths.Version);
            Rick.Cli.WriteLine("branch " + branch + ": latest " + remote + ", this copy " + Paths.Version
                + (newer ? " - an update is available" : " - up to date")
                + (Paths.IsManagedInstall ? "" : " (dev build: updates by rebuilding, not automatically)"));
            return 0;
        }

        public static string PowerShellPath()
        {
            string path = Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe");
            return File.Exists(path) ? path : "powershell.exe";
        }

        /// Installers from earlier updates, left in %TEMP%.
        public static void CleanUpOldInstallers()
        {
            try
            {
                foreach (string file in Directory.GetFiles(Path.GetTempPath(), "rick-install-*.ps1"))
                {
                    if (DateTime.UtcNow - File.GetLastWriteTimeUtc(file) > TimeSpan.FromMinutes(30)) File.Delete(file);
                }
            }
            catch (Exception) { }
        }
    }
}
