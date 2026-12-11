// Rick for Windows: an 8-bit desktop buddy.
//
//   rick.exe                          run him (tray icon, sprite, bubbles)
//   rick.exe --hook <Event> [claude|codex]   hook adapter: stdin JSON -> session record
//   rick.exe --hooks add|remove|status [--codex]   wire him into Claude Code / Codex
//   rick.exe --snapshot <dir>         render frames and a bubble to PNGs, then exit
//   rick.exe --render-panel <dir>     render the 2.0 windows, a thought picture and the GIF
//   rick.exe --version
//
// Built on the user's own PC by install.ps1 with the C# 5 compiler that ships
// with .NET Framework 4.x, so: no string interpolation, no ?., no tuples.
//
// Main stays free of WinForms and System.Drawing types: the JIT compiles each
// method on first call, so the hook path never loads those assemblies.

using System;
using System.IO;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;

namespace Rick
{
    internal static class Program
    {
        [STAThread]
        private static int Main(string[] args)
        {
            if (args.Length > 0)
            {
                switch (args[0])
                {
                    case "--hook":
                        HookRecorder.Run(args);
                        return 0;  // always: Rick must never be why a hook fails
                    case "--hooks":
                        return HookWiring.Cli(args);
                    case "--version":
                    case "-v":
                        Cli.WriteLine("rick " + Paths.Version);
                        return 0;
                    case "--help":
                    case "-h":
                        Cli.WriteLine(Help());
                        return 0;
                    case "--snapshot":
                        return SnapshotMain(args);
                    case "--render-panel":
                        return RenderPanelMain(args);
                    case "--check-update":
                        return Updater.Cli();
                }
            }
            // A Claude Code too old to know exec-form hooks runs `command`
            // alone, without its args, with the hook JSON on stdin. Starting a
            // second Rick there would be absurd; quietly do nothing instead.
            if (args.Length == 0 && StdinLooksLikeHookPayload()) return 0;
            return GuiMain();
        }

        private static string Help()
        {
            return "rick " + Paths.Version + " - an 8-bit desktop buddy.\n\n"
                + "  rick.exe                              run him\n"
                + "  rick.exe --hooks add|remove|status [--codex]\n"
                + "  rick.exe --hook <Event> [claude|codex]  (what the hooks call)\n"
                + "  rick.exe --snapshot <dir>             render PNGs and exit\n"
                + "  rick.exe --render-panel <dir>         render his panel and windows to PNGs\n"
                + "  rick.exe --check-update               compare with the latest VERSION\n"
                + "  rick.exe --version\n\n"
                + "Settings live in his tray icon, or right-click him.\n"
                + "https://github.com/Gitmealez/rubin-buddy";
        }

        private static int GuiMain()
        {
            return App.Run();
        }

        private static int SnapshotMain(string[] args)
        {
            if (args.Length < 2)
            {
                Cli.WriteLine("usage: rick.exe --snapshot <dir>");
                return 2;
            }
            return Snapshot.Run(args[1]);
        }

        private static int RenderPanelMain(string[] args)
        {
            if (args.Length < 2)
            {
                Cli.WriteLine("usage: rick.exe --render-panel <dir>");
                return 2;
            }
            return PanelRender.Run(args[1]);
        }

        private static bool StdinLooksLikeHookPayload()
        {
            try
            {
                IntPtr input = Native.GetStdHandle(-10 /* STD_INPUT_HANDLE */);
                if (input == IntPtr.Zero || input == new IntPtr(-1)) return false;
                if (Native.GetFileType(input) != Native.FILE_TYPE_PIPE) return false;
                byte[] first = new byte[1];
                for (int i = 0; i < 15; i++)
                {
                    int read, available;
                    if (!Native.PeekNamedPipe(input, first, 1, out read, out available, IntPtr.Zero)) return false;
                    if (read > 0) return first[0] == (byte)'{' || first[0] == (byte)' ' || first[0] == (byte)'\n';
                    System.Threading.Thread.Sleep(20);
                }
            }
            catch (Exception) { }
            return false;
        }
    }

    /// Where everything lives.
    internal static class Paths
    {
        private static string exeDir;
        private static string version;

        public static string ExePath
        {
            get { return Path.GetFullPath(Assembly.GetExecutingAssembly().Location); }
        }

        /// The install folder: wherever rick.exe is.
        public static string ExeDir
        {
            get
            {
                if (exeDir == null) exeDir = Path.GetDirectoryName(ExePath);
                return exeDir;
            }
        }

        /// %LOCALAPPDATA%\Rick, or RUBIN_STATE_DIR (tests). Session records
        /// live in its sessions folder; it doubles as the install folder.
        public static string StateBase
        {
            get
            {
                string fromEnv = Environment.GetEnvironmentVariable("RUBIN_STATE_DIR");
                if (!string.IsNullOrEmpty(fromEnv)) return Path.GetFullPath(fromEnv);
                return Path.Combine(LocalAppData, "Rick");
            }
        }

        public static string Sessions { get { return Path.Combine(StateBase, "sessions"); } }

        public static string LocalAppData
        {
            get
            {
                string dir = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
                if (string.IsNullOrEmpty(dir)) dir = Environment.GetEnvironmentVariable("LOCALAPPDATA");
                return dir;
            }
        }

        public static string UserProfile
        {
            get
            {
                string dir = Environment.GetEnvironmentVariable("USERPROFILE");
                if (string.IsNullOrEmpty(dir)) dir = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
                return dir;
            }
        }

        public static string DefaultInstallDir { get { return Path.Combine(LocalAppData, "Rick"); } }

        /// Installed by install.ps1 (which leaves .shipped-lines.sha behind), as
        /// opposed to a developer build. Only those update themselves.
        public static bool IsManagedInstall
        {
            get { return File.Exists(Path.Combine(ExeDir, ".shipped-lines.sha")); }
        }

        /// A file or folder next to rick.exe, or a few levels up: a dev build
        /// in windows\build finds the repo's frames and lines.txt.
        public static string Find(string name)
        {
            string dir = ExeDir;
            for (int i = 0; i < 4 && dir != null; i++)
            {
                string candidate = Path.Combine(dir, name);
                if (File.Exists(candidate) || Directory.Exists(candidate)) return candidate;
                dir = Path.GetDirectoryName(dir);
            }
            return Path.Combine(ExeDir, name);
        }

        public static string FramesDir
        {
            get
            {
                string fromEnv = Environment.GetEnvironmentVariable("RUBIN_FRAMES");
                return string.IsNullOrEmpty(fromEnv) ? Find("frames") : fromEnv;
            }
        }

        public static string LinesFile
        {
            get
            {
                string fromEnv = Environment.GetEnvironmentVariable("RUBIN_LINES");
                return string.IsNullOrEmpty(fromEnv) ? Find("lines.txt") : fromEnv;
            }
        }

        public static string Version
        {
            get
            {
                if (version == null)
                {
                    try { version = File.ReadAllText(Find("VERSION")).Trim(); }
                    catch (Exception) { version = ""; }
                    if (version.Length == 0) version = "0.0.0";
                }
                return version;
            }
        }

        /// A short stable tag for a folder, for per-install mutex/event names.
        public static string Tag(string path)
        {
            string normal = Path.GetFullPath(path).TrimEnd('\\', '/').ToLowerInvariant();
            return Hash.Sha256Hex(normal).Substring(0, 12);
        }
    }

    internal static class Hash
    {
        public static string Sha256Hex(string text)
        {
            byte[] bytes = Encoding.UTF8.GetBytes(text);
            byte[] digest;
            try
            {
                using (SHA256 sha = new SHA256CryptoServiceProvider()) digest = sha.ComputeHash(bytes);
            }
            catch (Exception)
            {
                using (SHA256 sha = new SHA256Managed()) digest = sha.ComputeHash(bytes);
            }
            StringBuilder sb = new StringBuilder(digest.Length * 2);
            foreach (byte b in digest) sb.Append(b.ToString("x2"));
            return sb.ToString();
        }
    }

    /// Output for the command-line modes. rick.exe is a GUI-subsystem program,
    /// so when nobody redirected its output it borrows the parent's console.
    internal static class Cli
    {
        private static TextWriter output;

        private static TextWriter Out
        {
            get
            {
                if (output != null) return output;
                IntPtr handle = Native.GetStdHandle(-11 /* STD_OUTPUT_HANDLE */);
                if (handle != IntPtr.Zero && handle != new IntPtr(-1))
                {
                    output = Console.Out;
                }
                else if (Native.AttachConsole(-1 /* ATTACH_PARENT_PROCESS */))
                {
                    IntPtr console = Native.CreateFile("CONOUT$", 0x40000000 /* GENERIC_WRITE */,
                        2 /* FILE_SHARE_WRITE */, IntPtr.Zero, 3 /* OPEN_EXISTING */, 0, IntPtr.Zero);
                    if (console != new IntPtr(-1))
                    {
                        StreamWriter writer = new StreamWriter(new FileStream(
                            new Microsoft.Win32.SafeHandles.SafeFileHandle(console, true), FileAccess.Write));
                        writer.AutoFlush = true;
                        output = writer;
                        output.WriteLine();
                    }
                }
                if (output == null) output = TextWriter.Null;
                return output;
            }
        }

        public static void WriteLine(string text)
        {
            try { Out.WriteLine(text); Out.Flush(); }
            catch (Exception) { }
        }
    }
}
