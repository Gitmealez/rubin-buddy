// Whether music is playing: Spotify, a YouTube tab, anything.
//
// Windows' Core Audio lists the audio sessions on each output device, which
// app owns each, and a peak meter for each, with no permission needed and
// nothing of the sound itself: only how loud it is right now. Checked once a
// second, and it takes three seconds of steady sound to count (a notification
// ding isn't music) and four of quiet to stop. A call isn't music either: an
// app using a microphone too is talking, and the usual meeting apps and
// dictation tools are left out entirely.
//
// Cheap by design: one meter reading per output device every second, which
// is all it takes while nothing plays; the full look at the sessions only
// when something is making sound, and every other second once the answer
// has held steady. Nothing about WHAT is playing is read or kept.

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;

namespace Rick
{
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    internal class MMDeviceEnumeratorCom
    {
    }

    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IMMDeviceEnumerator
    {
        [PreserveSig] int EnumAudioEndpoints(int dataFlow, int stateMask, out IMMDeviceCollection devices);
        [PreserveSig] int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice device);
        [PreserveSig] int GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out IMMDevice device);
        [PreserveSig] int RegisterEndpointNotificationCallback(IntPtr client);
        [PreserveSig] int UnregisterEndpointNotificationCallback(IntPtr client);
    }

    [ComImport, Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IMMDeviceCollection
    {
        [PreserveSig] int GetCount(out int count);
        [PreserveSig] int Item(int index, out IMMDevice device);
    }

    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IMMDevice
    {
        [PreserveSig] int Activate(ref Guid iid, int context, IntPtr parameters,
            [MarshalAs(UnmanagedType.IUnknown)] out object instance);
        [PreserveSig] int OpenPropertyStore(int access, out IntPtr properties);
        [PreserveSig] int GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
        [PreserveSig] int GetState(out int state);
    }

    [ComImport, Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioSessionManager2
    {
        [PreserveSig] int GetAudioSessionControl(IntPtr sessionGuid, int flags, out IntPtr control);
        [PreserveSig] int GetSimpleAudioVolume(IntPtr sessionGuid, int flags, out IntPtr volume);
        [PreserveSig] int GetSessionEnumerator(out IAudioSessionEnumerator sessions);
        [PreserveSig] int RegisterSessionNotification(IntPtr notification);
        [PreserveSig] int UnregisterSessionNotification(IntPtr notification);
        [PreserveSig] int RegisterDuckNotification([MarshalAs(UnmanagedType.LPWStr)] string sessionId, IntPtr notification);
        [PreserveSig] int UnregisterDuckNotification(IntPtr notification);
    }

    [ComImport, Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioSessionEnumerator
    {
        [PreserveSig] int GetCount(out int count);
        [PreserveSig] int GetSession(int index, out IAudioSessionControl2 session);
    }

    /// IAudioSessionControl's nine methods, then IAudioSessionControl2's.
    [ComImport, Guid("bfb7ff88-7239-4fc9-8fa2-07c950be9c6d"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioSessionControl2
    {
        [PreserveSig] int GetState(out int state);
        [PreserveSig] int GetDisplayName(out IntPtr name);
        [PreserveSig] int SetDisplayName([MarshalAs(UnmanagedType.LPWStr)] string name, IntPtr context);
        [PreserveSig] int GetIconPath(out IntPtr path);
        [PreserveSig] int SetIconPath([MarshalAs(UnmanagedType.LPWStr)] string path, IntPtr context);
        [PreserveSig] int GetGroupingParam(out Guid group);
        [PreserveSig] int SetGroupingParam(ref Guid group, IntPtr context);
        [PreserveSig] int RegisterAudioSessionNotification(IntPtr notifications);
        [PreserveSig] int UnregisterAudioSessionNotification(IntPtr notifications);
        [PreserveSig] int GetSessionIdentifier(out IntPtr id);
        [PreserveSig] int GetSessionInstanceIdentifier(out IntPtr id);
        [PreserveSig] int GetProcessId(out uint pid);
        [PreserveSig] int IsSystemSoundsSession();
        [PreserveSig] int SetDuckingPreference(bool optOut);
    }

    [ComImport, Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioMeterInformation
    {
        [PreserveSig] int GetPeakValue(out float peak);
        [PreserveSig] int GetMeteringChannelCount(out int count);
        [PreserveSig] int GetChannelsPeakValues(int count, IntPtr peaks);
        [PreserveSig] int QueryHardwareSupport(out int mask);
    }

    internal sealed class MusicWatcher
    {
        /// Quieter than this is silence (about -60 dBFS).
        public const float Threshold = 0.001f;
        private const int Render = 0, Capture = 1, Active = 1, ClsctxAll = 23;
        private static Guid MeterId = typeof(IAudioMeterInformation).GUID;
        private static Guid SessionsId = typeof(IAudioSessionManager2).GUID;

        /// Calls and meetings: never music, even with the microphone muted.
        private static readonly HashSet<string> Talking = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "ms-teams.exe", "teams.exe", "msteams.exe", "zoom.exe", "cpthost.exe", "slack.exe", "discord.exe",
            "discordptb.exe", "discordcanary.exe", "whatsapp.exe", "whatsapp.root.exe", "ciscocollabhost.exe",
            "webex.exe", "webexmta.exe", "atmgr.exe", "ciscowebexstart.exe", "skype.exe", "skypeapp.exe",
            "skypehost.exe", "lync.exe", "around.exe", "tuple.exe", "signal.exe", "telegram.exe",
            "gotomeeting.exe", "g2mcomm.exe", "ringcentral.exe", "bluejeans.exe", "chime.exe", "phoneexperiencehost.exe",
            // Dictation tools chime and keep a channel open; they're not music either.
            "wispr flow.exe", "wisprflow.exe", "voiceaccess.exe", "natspeak.exe", "dragonbar.exe", "sapisvr.exe",
            "textinputhost.exe", "talon.exe", "superwhisper.exe",
            // Windows' own surfaces.
            "shellexperiencehost.exe", "startmenuexperiencehost.exe", "searchhost.exe", "lockapp.exe",
            "systemsettings.exe",
        };

        public Action<bool> OnChange;
        public bool IsPlaying;
        /// The apps making sound at the last look, ignored ones included,
        /// for the Music From menu. Exe names.
        public readonly List<string> HeardApps = new List<string>();

        private readonly MusicDebounce debounce = new MusicDebounce();
        private readonly uint ownPid = DeskNative.GetCurrentProcessId();
        private readonly HashSet<string> playing = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        private readonly HashSet<string> calling = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        private readonly Dictionary<string, string> pathByExe = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        private readonly Dictionary<string, string> friendly = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        private readonly List<Output> outputs = new List<Output>();
        private readonly List<IAudioSessionManager2> inputs = new List<IAudioSessionManager2>();
        private IMMDeviceEnumerator devices;
        private double lastLook = -100;
        private double devicesAt = -100;
        private double retryAt;
        private bool broken;

        private sealed class Output
        {
            public IMMDevice Device;
            public IAudioMeterInformation Meter;
            public IAudioSessionManager2 Sessions;
            public bool Loud;
        }

        /// Once a second. `ignored`: exe names unticked under Music From.
        public void Poll(double now, ICollection<string> ignored)
        {
            bool heard;
            try
            {
                if (!Ready(now))
                {
                    heard = false;
                    HeardApps.Clear();
                }
                else if (!AnyLoud())
                {
                    heard = false;
                    HeardApps.Clear();
                }
                else if (debounce.Disagreements == 0 && now - lastLook < 1.9)
                {
                    heard = debounce.Heard;
                }
                else
                {
                    lastLook = now;
                    heard = Audible(ignored);
                }
            }
            catch (Exception e)
            {
                // No audio service, a device yanked mid-look: try again later.
                Log.Verbose("music: " + e.Message);
                broken = true;
                Drop();
                retryAt = now + 30;
                heard = false;
                HeardApps.Clear();
            }
            if (debounce.Feed(heard)) Update();
        }

        /// You ticked or unticked an app: look again now, no waiting.
        public void Reconsider(ICollection<string> ignored)
        {
            bool heard = false;
            foreach (string app in HeardApps)
            {
                if (!ignored.Contains(app)) heard = true;
            }
            debounce.Reset(heard);
            lastLook = -100;
            Update();
        }

        private void Update()
        {
            bool now = debounce.Heard;
            if (now == IsPlaying) return;
            IsPlaying = now;
            if (OnChange != null) OnChange(now);
        }

        private bool Ready(double now)
        {
            if (broken && now < retryAt) return false;
            broken = false;
            if (devices == null) devices = (IMMDeviceEnumerator)new MMDeviceEnumeratorCom();
            // Headphones plugged in, a monitor's speakers: refresh the list now and then.
            if (now - devicesAt >= 15 || outputs.Count == 0 && now - devicesAt >= 5)
            {
                devicesAt = now;
                Drop();
                if (devices == null) devices = (IMMDeviceEnumerator)new MMDeviceEnumeratorCom();
                IMMDeviceCollection list;
                if (devices.EnumAudioEndpoints(Render, Active, out list) == 0 && list != null)
                {
                    int count;
                    list.GetCount(out count);
                    for (int i = 0; i < count; i++)
                    {
                        IMMDevice device;
                        if (list.Item(i, out device) != 0 || device == null) continue;
                        object meter, sessions;
                        if (device.Activate(ref MeterId, ClsctxAll, IntPtr.Zero, out meter) != 0
                            || device.Activate(ref SessionsId, ClsctxAll, IntPtr.Zero, out sessions) != 0)
                        {
                            Marshal.ReleaseComObject(device);
                            continue;
                        }
                        Output output = new Output();
                        output.Device = device;
                        output.Meter = (IAudioMeterInformation)meter;
                        output.Sessions = (IAudioSessionManager2)sessions;
                        outputs.Add(output);
                    }
                    Marshal.ReleaseComObject(list);
                }
            }
            return outputs.Count > 0;
        }

        /// Is anything at all coming out of any speaker? One reading a device.
        private bool AnyLoud()
        {
            bool any = false;
            foreach (Output output in outputs)
            {
                float peak;
                output.Loud = output.Meter.GetPeakValue(out peak) == 0 && peak > Threshold;
                if (output.Loud) any = true;
            }
            return any;
        }

        /// Apps with sound going out right now and no microphone in use.
        private bool Audible(ICollection<string> ignored)
        {
            playing.Clear();
            foreach (Output output in outputs)
            {
                if (output.Loud) Sessions(output.Sessions, true, playing);
            }
            HeardApps.Clear();
            if (playing.Count == 0) return false;
            // Only now ask about microphones: a call isn't music.
            calling.Clear();
            ListInputs();
            foreach (IAudioSessionManager2 input in inputs) Sessions(input, false, calling);
            ReleaseInputs();
            foreach (string app in playing)
            {
                if (!calling.Contains(app)) HeardApps.Add(app);
            }
            HeardApps.Sort(StringComparer.OrdinalIgnoreCase);
            foreach (string app in HeardApps)
            {
                if (!ignored.Contains(app)) return true;
            }
            return false;
        }

        /// Active sessions' apps; for output, only the ones actually sounding.
        private void Sessions(IAudioSessionManager2 manager, bool output, HashSet<string> into)
        {
            IAudioSessionEnumerator list;
            if (manager.GetSessionEnumerator(out list) != 0 || list == null) return;
            try
            {
                int count;
                list.GetCount(out count);
                for (int i = 0; i < count; i++)
                {
                    IAudioSessionControl2 session;
                    if (list.GetSession(i, out session) != 0 || session == null) continue;
                    try
                    {
                        int state;
                        if (session.GetState(out state) != 0 || state != Active) continue;
                        if (session.IsSystemSoundsSession() == 0) continue;
                        uint pid;
                        if (session.GetProcessId(out pid) < 0 || pid == 0 || pid == ownPid) continue;
                        if (output)
                        {
                            IAudioMeterInformation meter = session as IAudioMeterInformation;
                            float peak;
                            if (meter == null || meter.GetPeakValue(out peak) != 0 || peak <= Threshold) continue;
                        }
                        string exe = ProcessNames.Exe(pid);
                        if (output && Talking.Contains(exe)) continue;
                        if (output && !pathByExe.ContainsKey(exe))
                        {
                            string path = ProcessNames.Path(pid);
                            if (path != null) pathByExe[exe] = path;
                        }
                        into.Add(exe);
                    }
                    finally
                    {
                        Marshal.ReleaseComObject(session);
                    }
                }
            }
            finally
            {
                Marshal.ReleaseComObject(list);
            }
        }

        private void ListInputs()
        {
            IMMDeviceCollection list;
            if (devices.EnumAudioEndpoints(Capture, Active, out list) != 0 || list == null) return;
            int count;
            list.GetCount(out count);
            for (int i = 0; i < count; i++)
            {
                IMMDevice device;
                if (list.Item(i, out device) != 0 || device == null) continue;
                object sessions;
                if (device.Activate(ref SessionsId, ClsctxAll, IntPtr.Zero, out sessions) == 0)
                    inputs.Add((IAudioSessionManager2)sessions);
                Marshal.ReleaseComObject(device);
            }
            Marshal.ReleaseComObject(list);
        }

        private void ReleaseInputs()
        {
            foreach (IAudioSessionManager2 input in inputs) Marshal.ReleaseComObject(input);
            inputs.Clear();
        }

        private void Drop()
        {
            foreach (Output output in outputs)
            {
                try
                {
                    Marshal.ReleaseComObject(output.Meter);
                    Marshal.ReleaseComObject(output.Sessions);
                    Marshal.ReleaseComObject(output.Device);
                }
                catch (Exception) { }
            }
            outputs.Clear();
            ReleaseInputs();
            if (broken && devices != null)
            {
                try { Marshal.ReleaseComObject(devices); }
                catch (Exception) { }
                devices = null;
            }
        }

        /// "Spotify", "Google Chrome": the app's own description of itself.
        public string FriendlyName(string exe)
        {
            string name;
            if (friendly.TryGetValue(exe, out name)) return name;
            name = null;
            string path;
            if (pathByExe.TryGetValue(exe, out path))
            {
                try
                {
                    FileVersionInfo info = FileVersionInfo.GetVersionInfo(path);
                    name = !string.IsNullOrEmpty(info.FileDescription) ? info.FileDescription.Trim()
                        : !string.IsNullOrEmpty(info.ProductName) ? info.ProductName.Trim() : null;
                }
                catch (Exception) { }
            }
            if (string.IsNullOrEmpty(name))
            {
                name = exe.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) ? exe.Substring(0, exe.Length - 4) : exe;
                if (name.Length > 0) name = char.ToUpperInvariant(name[0]) + name.Substring(1);
            }
            friendly[exe] = name;
            return name;
        }
    }
}
