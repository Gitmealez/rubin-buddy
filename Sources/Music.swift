import AppKit
import CoreAudio
import Darwin
import ImageIO
import UniformTypeIdentifiers

// MARK: - Music

/// Whether music is playing — Spotify, Apple Music, a YouTube tab, anything.
///
/// Two sources. Spotify and Apple Music announce play and pause to the whole
/// system, instantly; for them that's the truth. Everything else comes from
/// Core Audio's list of processes using the sound output, which needs no
/// permission and carries nothing of the sound itself — only which apps are
/// making some. That's checked once a second, and it takes a few seconds of
/// steady output to count (a notification ding isn't music) and a few of quiet
/// to stop. A call isn't music either: an app using the microphone too is
/// talking, and the usual meeting apps are left out entirely.
///
/// Nothing about WHAT is playing is read or kept.
final class MusicWatcher: NSObject {
    var onChange: ((Bool) -> Void)?
    private(set) var isPlaying = false

    /// Players that announce themselves, by family, and their last word.
    private var announced: [String: Bool] = [:]
    /// Debounced Core Audio verdict for everyone else.
    private var heard = false
    private var disagreements = 0
    private var lastLook = Date.distantPast
    /// Each audio process's app. A process object keeps its id for life, so
    /// this is asked once per process rather than every second.
    private var families: [AudioObjectID: String] = [:]

    private static let players = [
        "com.spotify.client.PlaybackStateChanged": "com.spotify.client",
        "com.apple.Music.playerInfo": "com.apple.Music",
    ]
    /// Apple's own processes make sound for all sorts of reasons (screen
    /// mirroring, dictation, alerts); only these are listening material.
    private static let appleListening: Set<String> = [
        "com.apple.Music", "com.apple.podcasts", "com.apple.TV", "com.apple.Safari",
        "com.apple.WebKit", "com.apple.QuickTimePlayerX", "com.apple.iTunes",
    ]
    /// Calls and meetings: never music, even with the microphone muted.
    private static let talking: Set<String> = [
        "us.zoom.xos", "com.microsoft.teams", "com.microsoft.teams2", "Cisco-Systems.Spark",
        "com.cisco.webexmeetingsapp", "com.tinyspeck.slackmacgap", "com.hnc.Discord",
        "net.whatsapp.WhatsApp", "com.skype.skype", "co.around.Around", "app.tuple.app",
    ]
    /// Apps that keep a sound channel open when silent — dictation tools that
    /// chime — don't count unless you tick them back in under Music From.
    private static let ignoredByDefault: Set<String> = [
        "com.electron.wispr-flow", "com.superduper.superwhisper", "com.goodsnooze.MacWhisper",
    ]
    private static let ignoredKey = "buddyIgnoredAudio"
    private static let countedKey = "buddyCountedAudio"
    /// What you've said about particular apps: ignore this one, count that one.
    var ignored: Set<String> {
        Set(preferences.stringArray(forKey: Self.ignoredKey) ?? [])
            .union(Self.ignoredByDefault.subtracting(preferences.stringArray(forKey: Self.countedKey) ?? []))
    }
    /// The apps making sound at the last look, ignored ones included — for the menu.
    private(set) var heardApps: Set<String> = []

    func setCounts(_ app: String, _ counts: Bool) {
        var ignore = Set(preferences.stringArray(forKey: Self.ignoredKey) ?? [])
        var count = Set(preferences.stringArray(forKey: Self.countedKey) ?? [])
        if counts { ignore.remove(app); count.insert(app) } else { ignore.insert(app); count.remove(app) }
        preferences.set(Array(ignore), forKey: Self.ignoredKey)
        preferences.set(Array(count), forKey: Self.countedKey)
        disagreements = 0
        lastLook = .distantPast  // look again at the next poll
        heard = !audibleFamilies().subtracting(announced.keys).isEmpty
        update()
    }

    override init() {
        super.init()
        let center = DistributedNotificationCenter.default()
        for name in Self.players.keys {
            // deliverImmediately: AppKit suspends distributed notifications for
            // an app that isn't active, and a menu bar buddy never is.
            center.addObserver(
                self, selector: #selector(playerChanged(_:)), name: Notification.Name(name),
                object: nil, suspensionBehavior: .deliverImmediately)
        }
        // A player that quits mid-song says nothing on the way out.
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appQuit(_:)),
            name: NSWorkspace.didTerminateApplicationNotification, object: nil)
    }

    @objc private func playerChanged(_ note: Notification) {
        guard let player = Self.players[note.name.rawValue] else { return }
        if Buddy.debug {
            FileHandle.standardError.write("player \(player): \(note.userInfo?["Player State"] ?? "?")\n".data(using: .utf8)!)
        }
        announced[player] = note.userInfo?["Player State"] as? String == "Playing"
        update()
    }

    @objc private func appQuit(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if let id = app?.bundleIdentifier, announced[id] != nil {
            announced[id] = false
            update()
        }
    }

    /// Once a second. Three seconds of sound to start, four of quiet to stop.
    /// A full look costs a few milliseconds of round trips to Core Audio, so:
    /// none at all while nothing is using the speakers, and once the answer
    /// has held steady, every other second is plenty.
    func poll() {
        let now: Bool
        if !Self.speakersInUse() {
            now = false
            heardApps = []
        } else if disagreements == 0, Date().timeIntervalSince(lastLook) < 1.9 {
            now = heard
        } else {
            lastLook = Date()
            let audible = audibleFamilies().subtracting(announced.keys)
            now = !audible.isEmpty
            if Buddy.debug, now != heard {
                FileHandle.standardError.write("audio: \(audible.sorted()) announced: \(announced)\n".data(using: .utf8)!)
            }
        }
        disagreements = now == heard ? 0 : disagreements + 1
        if disagreements >= (now ? 3 : 4) {
            heard = now
            disagreements = 0
            update()
        }
    }

    private func update() {
        let playing = heard || announced.values.contains(true)
        guard playing != isPlaying else { return }
        isPlaying = playing
        onChange?(playing)
    }

    /// `com.google.Chrome.helper` plays for `com.google.Chrome`.
    private static func family(_ bundle: String) -> String {
        bundle.split(separator: ".").prefix(3).joined(separator: ".")
    }

    private static func flag(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    /// Is anything at all playing through the default output? One cheap
    /// question that rules out the full look most of the day.
    static func speakersInUse() -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr
        else { return true }  // can't tell: take the full look
        return flag(device, kAudioDevicePropertyDeviceIsRunningSomewhere)
    }

    /// Apps with sound going out right now and no microphone in use.
    private func audibleFamilies() -> Set<String> {
        guard #available(macOS 14.2, *) else { return [] }
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var bytes: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &bytes) == noErr, bytes > 0
        else { return [] }
        var processes = [AudioObjectID](repeating: 0, count: Int(bytes) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &bytes, &processes) == noErr
        else { return [] }
        families = families.filter { processes.contains($0.key) }

        func bundle(_ process: AudioObjectID) -> String? {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyBundleID, mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            var value: Unmanaged<CFString>?
            var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr,
                let id = value?.takeRetainedValue() as String?, !id.isEmpty
            else { return nil }
            return id
        }

        func app(_ process: AudioObjectID) -> String? {
            if let known = families[process] { return known.isEmpty ? nil : known }
            let found = bundle(process).map(Self.family) ?? ""  // unnamed helpers: can't tell
            families[process] = found
            return found.isEmpty ? nil : found
        }

        let playing = Set(processes.filter { Self.flag($0, kAudioProcessPropertyIsRunningOutput) }
            .compactMap(app))
            .filter { !Self.talking.contains($0)
                && (!$0.hasPrefix("com.apple.") || Self.appleListening.contains($0)) }
        guard !playing.isEmpty else { heardApps = []; return [] }
        // Only the playing apps' processes need asking about the microphone.
        let calling = Set(processes.filter { app($0).map(playing.contains) == true
            && Self.flag($0, kAudioProcessPropertyIsRunningInput) }.compactMap(app))
        heardApps = playing.subtracting(calling)
        return heardApps.subtracting(ignored)
    }
}
