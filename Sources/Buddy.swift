import AppKit
import CoreAudio
import Darwin
import ImageIO
import UniformTypeIdentifiers

// MARK: - Controller

final class Buddy: NSObject, NSMenuDelegate {
    private let sprites: SpriteSet
    private let window: NSWindow
    private let view: SpriteView
    private let stateFile: URL
    private let linesFile: URL

    private let bubble = Bubble()
    private var statusItem: NSStatusItem?
    private var companionWindow: NSPanel?
    private var companionPanel: CompanionPanel?
    private var savedWindow: NSPanel?
    private var sessions: [AgentSession] = []
    private var lastSessionEvent = ""
    private var sessionCache: [String: (Date, AgentSession)] = [:]
    private var acknowledged = preferences.dictionary(forKey: "buddyReviewed") as? [String: Double] ?? [:]
    private var focusUntil: Date? = {
        let time = preferences.double(forKey: "buddyFocusUntil")
        return time > Date().timeIntervalSince1970 ? Date(timeIntervalSince1970: time) : nil
    }()
    private var isFocusing: Bool { focusUntil.map { $0 > Date() } ?? false }
    private var showStatusLabel: Bool {
        preferences.object(forKey: "buddyShowStatus") as? Bool ?? true
    }
    private var keptThoughts: [String] {
        get { preferences.stringArray(forKey: "buddyKeptThoughts") ?? [] }
        set { preferences.set(newValue, forKey: "buddyKeptThoughts") }
    }
    private var pixel: Double = 4
    private var requestedScale: Double
    /// Guards against re-entering the resize from the notification it posts.
    private var adjustingScale = false

    private var currentAnimation = "idle"
    private var frameIndex = 0
    private var ticksOnFrame = 0
    /// Animation to run once the transition gesture currently playing finishes.
    private var pendingTarget: String?
    private var timer: Timer?

    private var lastStateStamp: Date?
    private var ticksSinceStatePoll = 0
    private var ticksUntilSpeaking = 0
    /// Shuffled deck, so every line plays before any repeats. Persisted, and
    /// that matters more than it looks: auto-updates restart him, and an
    /// in-memory deck meant every release re-dealt from the top — with weekly
    /// releases, nobody ever got deep enough into the deck to avoid repeats.
    private var lineBag: [String] = []
    private var bagSourceHash = ""
    private var deckRestored = false
    private static let deckKey = "buddyDeck"
    private static let deckSourceKey = "buddyDeckSource"

    /// The last ~50 lines he actually said, newest last. Contextual draws are
    /// filtered against this — the theme pools are small (a dozen lines), and
    /// drawing WITH replacement from them made same-day repeats near-certain.
    private var recentLines: [String] =
        preferences.stringArray(forKey: "buddyRecentLines") ?? []
    private static let recentKey = "buddyRecentLines"
    private static let recentCap = 50

    // Contextual speech: the moment picks the theme, the theme picks the line.
    private var lastContextual = Date.distantPast
    /// Start of the current unbroken stretch of Claude Code activity.
    private var activeSince = Date()
    private var lastStateEvent = Date()
    /// Set while he's in the shades-up "your turn" state.
    private var waitingSince: Date?
    private var saidWaitingLine = false

    // Idle fidgets. Only ever started FROM idle, so returning to idle when one
    // ends is always right; a real state event cancels the return outright.
    private var fidgetUntil: Date?
    private var nextFidgetAt = Date.distantFuture
    private var lastFidget = ""

    // Music. Headphones go on when anything plays music, and he grooves
    // through the work — only Claude needing you takes them off.
    private let music = MusicWatcher()
    private static let grooveKey = "buddyGroove"
    private var grooveEnabled: Bool { preferences.object(forKey: Self.grooveKey) as? Bool ?? true }
    private var grooveWanted: Bool { grooveEnabled && music.isPlaying && !isFocusing && !isBreathing }
    /// The headphones-on states. Leaving them always goes through "unphones".
    private static let musicStates: Set<String> = [
        "phones", "groove", "charge-phones", "flip-phones", "land-phones", "feel", "fingerup", "sway",
    ]
    /// When the music last stopped. Its return after a long silence earns a word.
    private var musicStoppedAt = Date.distantPast

    // Perching. He stands on the front window and hops when it changes.
    private static let perchKey = "buddyPerch"
    private static let perchSpotKey = "buddyPerchSpot"
    private var perchEnabled: Bool { preferences.bool(forKey: Self.perchKey) }
    /// How far along the window's edge he stands: 0 left, 1 right. Set by
    /// dragging him along it.
    private var perchSpot = preferences.object(forKey: "buddyPerchSpot") as? Double ?? 0.85
    /// The window he's on; 0 is his home spot; nil means look again and hop.
    private var perchedOn: CGWindowID?
    private var perchFrame: NSRect?
    private var perchApp: String?
    /// Where you've put him inside each app's windows, as fractions of the
    /// window (x from the left, y from the bottom). Wins over the top edge.
    private static let appSpotsKey = "buddyAppSpots"
    private var appSpots = preferences.dictionary(forKey: "buddyAppSpots") as? [String: [Double]] ?? [:]
    /// The band at a window's top kept clear inside it: title bar and toolbar.
    private static let toolbarBand = 92.0
    /// A different window came to the front, and when. Hops wait a beat for it
    /// to settle, so flicking through Cmd-Tab doesn't send him bouncing.
    private var perchCandidate: (id: CGWindowID, since: Date)?
    private var ticksSincePerchPoll = 0
    /// Poll every tick until then: the window he's on is being dragged.
    private var perchFastUntil = Date.distantPast
    private var isDragging = false

    private struct Hop {
        let from: NSPoint
        let to: NSPoint
        /// Liftoff. Before it he's still in the crouch.
        let start: Date
        let duration: TimeInterval
        let height: Double
        /// A real jump. Otherwise he glides the same arc in whatever he's
        /// doing: headphones on, seated, shades up.
        let leaps: Bool
        /// The full jump: charge, spin, land. Short hops skip the ceremony.
        let charged: Bool
        /// Whole turns of the tuck in the air, and which way he's travelling.
        let spins: Int
        let rightward: Bool
        /// Headphones on: the jump in its headphones-on frames.
        let phones: Bool
        /// What to go back to after landing.
        let resume: String?
        var launched = false
    }
    /// One-shot effects left behind (the launch burst), held until they finish.
    private var effects: [NSWindow] = []

    // Strolls: now and then, in the quiet, he walks a little way along the
    // edge he's on, looks around, and walks back to his spot.
    private struct Stroll {
        var target: Double
        var returning = false
        var pauseUntil: Date?
    }
    private var stroll: Stroll?
    /// How far he's walked from his spot; added to wherever his spot is.
    private var strollOffset = 0.0
    /// His spot before any stroll, as the last perch look placed it.
    private var perchBase: NSPoint?
    private var strollHome = NSPoint.zero

    // Thrown: a little physics until he lands on something.
    private struct Fling {
        var position: NSPoint
        var velocity: CGVector
        var spin = 0.0
        var last = Date()
        let started = Date()
        let phones: Bool
    }
    private var fling: Fling?
    private var heldWithPhones = false
    /// After a landing, give it a moment before he goes back to his spot.
    private var perchPauseUntil = Date.distantPast

    // Reactions to how Claude's work goes, per session: the failure and the
    // recovery each session last reported, so each is reacted to once.
    private var seenTurns: [String: (failed: Double, recovered: Double)] = [:]
    private var lastWince = Date.distantPast
    private var lastPump = Date.distantPast
    /// The run that just finished was a long one: it ends with "proud".
    private var lastRunWasLong = false
    /// Any session working right now: he glows.
    private var claudeWorking = false
    private var ticksSinceGlow = 0

    // Moments in the groove, every minute or so.
    private var nextMomentAt = Date.distantFuture
    private var lastMoment = ""
    private var minuteTicks = 0

    // 2.0: a little helper for every running subagent, in a child window
    // beside him like the candle.
    private var helpersWindow: NSWindow?
    private let helpersView = HelpersView(frame: .zero)
    /// The permission wait he last knocked for: one knock per request.
    private var knockedFor = ""
    /// News to tell (2.0): he waved, and the next click opens What's New.
    private var newsPending = false
    private var welcomeWindow: NSPanel?
    private var welcomeIsFirstRun = false
    private static let welcomeKey = "buddyWelcomeVersion"
    /// A line under the companion panel: "Saved on this Mac." and the like.
    private var panelNotice = ""
    private var hostNameCache: [String: String] = [:]

    // The candle for a quiet sit, in a child window beside him.
    private var candleWindow: NSWindow?
    private let candleView = SpriteView(frame: .zero)
    private var candleFrame = 0
    private var candleTicks = 0

    // Seasonal outfits: "seasonal" follows the calendar; or always one; or none.
    private static let outfitKey = "buddyOutfit"
    private static let outfitNames: [(String, String)] = [
        ("witch", "Witch Hat"), ("santa", "Santa Hat"), ("beanie", "Beanie"), ("party", "Party Hat"),
    ]
    private var outfitChoice: String { preferences.string(forKey: Self.outfitKey) ?? "seasonal" }
    /// What he's wearing right now. Refreshed once a minute, so the season
    /// arrives on its own.
    private var outfit: String?
    private var hop: Hop?
    /// A pose asked for mid-jump. It plays once he lands.
    private var afterHop: String?
    /// Poses he jumps from. Anything holding a prop or sitting glides instead.
    private static let leapingPoses: Set<String> = [
        "idle", "think", "stroke", "nod", "glance", "adjust", "glint", "land", "touchdown",
        "groove", "land-phones", "feel", "fingerup", "sway", "walk", "grabbed", "held",
        "wince", "fistpump", "proud",
    ]
    /// Shorter than this, a jump is a hop: no charge, no spin.
    private static let chargedJumpFrom = 120.0

    /// Seconds you've spent actively at the machine since your last real break.
    private var activeSeconds: TimeInterval = 0
    private var ticksSincePresencePoll = 0

    /// The seated states. Entering meditate goes through sitdown; leaving any of
    /// them goes through standup — request() enforces both.
    private static let sittingStates: Set<String> = ["sitdown", "meditate", "sleep"]

    /// Pending steps of a guided breath; empty means not breathing.
    private var breathWork: [DispatchWorkItem] = []
    private var isBreathing: Bool { !breathWork.isEmpty }

    /// Why he's seated, when he is — each reason has its own "stand up" rule.
    /// "away": you left; your return ends it. "night": it's late; morning (or
    /// an event) ends it. "long": Claude's been at one task a while; the Stop
    /// ends it. nil: you asked for the sit, so it's yours to end.
    private var sitReason: String?

    /// When the current unbroken run of think/stroke began; nil when not busy.
    private var busySince: Date?

    /// The last thing he said, surfaced in the menu for anyone who caught the
    /// bubble vanishing and wondered.
    private var lastSaid = preferences.string(forKey: "buddyLastThought") ?? ""

    /// Quiet for an Hour: every unprompted mouth stays shut until this passes.
    /// Persisted, because an auto-update restarting him mid-meeting must not
    /// un-mute him. Explicit asks (clicks, Say Something, the breath) still work.
    private var quietUntil =
        Date(timeIntervalSince1970: preferences.double(forKey: "buddyQuietUntil"))
    private static let quietKey = "buddyQuietUntil"
    private var inQuietHour: Bool { Date() < quietUntil }

    private let localVersion: String
    /// True when running from the installed location, where update.sh applies.
    /// A developer checkout updates with git, not by being overwritten.
    private let isManagedInstall: Bool
    private var updateTimer: Timer?

    private static let originKey = "buddyOrigin"
    private static let scaleKey = "buddyScale"
    private static let chatterKey = "buddyChatter"
    private static let autoUpdateKey = "buddyAutoUpdate"
    private static let updateCheckInterval: TimeInterval = 6 * 60 * 60
    private static let tickInterval = 1.0 / 30.0
    private static let ticksPerSecond = 30
    private static let statePollTicks = 6  // ~200ms

    /// Seconds of quiet between unprompted lines; nil means he stays silent.
    static var quietSecondsRange: ClosedRange<Int>? = 150...420
    /// RUBIN_DEBUG=1 logs every animation change to stderr.
    static var debug = false
    /// True when RUBIN_SCALE / a scale argument was given at launch — an
    /// explicit ask that outranks the remembered menu choice for this run.
    static var scaleFromLaunch = false
    /// Likewise for RUBIN_CHATTER.
    static var chatterFromLaunch = false

    // Contextual-speech timing. Vars, not lets, so RUBIN_CTX_FAST can shrink
    // them for testing — the triggers are otherwise hours apart by design.
    /// Minimum gap between contextual lines, shared across all three triggers.
    static var ctxCooldown: TimeInterval = 15 * 60
    /// How long Claude must be waiting on you before he says something.
    static var ctxWait: TimeInterval = 3 * 60
    /// Unbroken activity before he suggests stepping away.
    static var ctxStretch: TimeInterval = 2 * 60 * 60
    /// A pause longer than this ends the stretch.
    static var ctxGap: TimeInterval = 15 * 60
    /// Quiet time between idle fidgets, and how long one runs. Between turns he
    /// used to be a two-frame bob for minutes on end — most of what anyone ever
    /// saw of him. Now idleness has a life of its own.
    static var fidgetEvery: ClosedRange<Double> = 20...55
    static var fidgetLength: ClosedRange<Double> = 3.5...7
    /// The re-arm used when he COMES TO REST (nod/idle event). The general
    /// re-arm on every event meant active sessions starved fidgets completely —
    /// events landed faster than the 25-75s timer could ever expire. Coming to
    /// rest is different from being interrupted: a gesture should arrive soon.
    static var fidgetAfterRest: ClosedRange<Double> = 8...25
    /// Break nudge: after this long actively at the machine — keyboard or mouse
    /// input within the last minute, YOUR presence, not Claude's activity — he
    /// suggests going to live a little.
    static var breakEvery: TimeInterval = 90 * 60
    /// Being away from the machine this long counts as a break taken.
    static var breakReset: TimeInterval = 15 * 60
    /// When you've been away this long, he sits down and meditates.
    static var meditateAfter: TimeInterval = 8 * 60
    /// Late at night, away this long, and he nods off.
    static var sleepAfter: TimeInterval = 12 * 60
    /// A busy pose (think/stroke) with no state event for this long means the
    /// session died without a Stop; he drifts back to idle.
    static var busyStaleAfter: TimeInterval = 30 * 60
    /// Claude working one task longer than this: he sits down and keeps watch —
    /// patience reads better than ten more minutes of beard-stroking.
    static var longTaskAfter: TimeInterval = 10 * 60
    /// Local hours (start, end) between which idle becomes the seated pose.
    static var nightWindow = (start: 23, end: 5)

    private static let sizeChoices: [(String, Double)] = [
        ("Tiny", 2.0), ("Small", 2.5), ("Medium", 3.5), ("Large", 5.0),
    ]
    private static let chatterChoices: [(String, ClosedRange<Int>?)] = [
        ("Silent", nil), ("Quiet", 300...900), ("Normal", 150...420), ("Talkative", 45...120),
    ]

    private static let fallbackLines = ["Let it breathe.", "Slower.", "Less."]

    init(sprites: SpriteSet, scale: Double, stateFile: URL, linesFile: URL) {
        self.sprites = sprites
        self.stateFile = stateFile
        self.linesFile = linesFile
        // Precedence: an explicit env/argument beats the remembered menu choice
        // (you typed it, you meant it); the menu choice beats the default.
        let stored = preferences.double(forKey: Self.scaleKey)
        self.requestedScale = Buddy.scaleFromLaunch ? scale : (stored > 0 ? stored : scale)

        let here = appDirectory
        self.localVersion =
            (try? String(contentsOf: here.appendingPathComponent("VERSION"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "0.0.0"
        let installDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".rubin-buddy")
        self.isManagedInstall =
            here.standardizedFileURL.path == installDir.standardizedFileURL.path

        view = SpriteView(frame: .zero)
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
            styleMask: .borderless, backing: .buffered, defer: false)

        super.init()

        // Standing on windows is new. A fresh install starts with it; anyone who
        // already put him somewhere keeps that spot until they choose it.
        let returning = preferences.bool(forKey: "buddyHasRun")
        if preferences.object(forKey: Self.perchKey) == nil {
            preferences.set(!returning, forKey: Self.perchKey)
        }

        if !Buddy.chatterFromLaunch,
            let stored = preferences.string(forKey: Self.chatterKey),
            let match = Self.chatterChoices.first(where: { $0.0 == stored })
        {
            Self.quietSecondsRange = match.1
        }

        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .stationary]
        window.contentView = view

        // Pick the scale from the display his saved position sits on, before the
        // window exists. Using NSScreen.main here would bring him up at the
        // laptop's scale even when he's parked on a monitor with a different one,
        // and nothing would correct it until some screen notification fired.
        pixel = snappedPixelSize(
            scale: requestedScale,
            screen: Self.screen(containing: Self.storedOriginPoint()) ?? NSScreen.main)
        let size = spriteSize()
        window.setFrame(NSRect(origin: savedOrigin(size: size), size: size), display: false)

        view.setAccessibilityElement(true)
        view.setAccessibilityLabel("Rick. Click for a thought; right-click for settings.")
        view.onGrab = { [weak self] in
            guard let self else { return }
            self.bubble.hide()
            self.isDragging = true
            self.cancelHop()
            self.fling = nil  // caught mid-air
        }
        view.onDragStart = { [weak self] in self?.pickedUp() }
        view.onClick = { [weak self] in
            guard let self else { return }
            self.isDragging = false
            // Mid-breath, a click means "enough" — he stands, nothing more.
            if self.isBreathing {
                self.cancelBreath(standUp: true)
                return
            }
            if self.newsPending {
                self.presentWelcome()
                return
            }
            // An agent is waiting on you: he takes you to it.
            if self.takeMeToWaitingSession() { return }
            if self.isFocusing { self.speakLine(); return }
            // Waiting on you, eyes on you: a nod would drop the shades and lose
            // the waiting posture. He's already giving you his attention. And
            // with the headphones on, a nod is what he's already doing.
            if self.currentAnimation == "look" || Self.musicStates.contains(self.currentAnimation) {
                self.speakLine()
                return
            }
            self.request("nod")
            self.speakLine()
        }
        view.onDragEnd = { [weak self] velocity in
            guard let self else { return }
            self.isDragging = false
            if hypot(velocity.dx, velocity.dy) > 650,
                !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            {
                self.throwHim(velocity)
            } else {
                self.dropped()
                let next = self.afterHop ?? self.restingPose()
                self.afterHop = nil
                if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    self.request(next)
                } else {
                    self.play("touchdown")
                    self.pendingTarget = next
                }
            }
        }
        view.glowRadius = pixel * 1.6
        music.onChange = { [weak self] playing in self?.musicChanged(playing) }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if let app, app.processIdentifier != getpid() { PerchTarget.lastOtherApp = app }
            self?.ticksSincePerchPoll = 999  // look now, not in half a second
        }
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != getpid() {
            PerchTarget.lastOtherApp = front
        }
        view.onRightClick = { [weak self] event in
            guard let self else { return }
            NSMenu.popUpContextMenu(self.buildMenu(), with: event, for: self.view)
        }

        try? FileManager.default.createDirectory(
            at: stateFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Whatever state the previous session left on disk is history, not news —
        // without this he'd replay a stale "stroke" from last week at every launch.
        lastStateStamp =
            (try? FileManager.default.attributesOfItem(atPath: stateFile.path))?[
                .modificationDate] as? Date

        NotificationCenter.default.addObserver(
            self, selector: #selector(screenChanged),
            name: NSWindow.didChangeScreenNotification, object: window)
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensRearranged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)

        installStatusItem()
        scheduleNextLine()
        scheduleNextFidget()
        helpersView.frames = sprites.animations["helper"]?.frames ?? []

        // 2.0. New here: a welcome card, a moment after he appears. Had him
        // before: a wave and "click me", never a window popping up mid-typing
        // after an auto-update. The 1.x one-liners are covered by the card.
        if preferences.string(forKey: Self.welcomeKey) != "2" {
            preferences.set("2", forKey: Self.welcomeKey)
            for key in ["buddyNews3", "buddyNews4", "buddyWelcome2"] { preferences.set(true, forKey: key) }
            if returning {
                DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
                    guard let self, !self.isBreathing, !self.isFocusing else { return }
                    self.newsPending = true
                    if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { self.request("wave") }
                    if !self.inQuietHour { self.say("I’m 2.0 now. Click me for what’s new.") }
                }
            } else {
                welcomeIsFirstRun = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in self?.presentWelcome() }
            }
        }

        if !preferences.bool(forKey: "buddyWelcome2") {
            preferences.set(true, forKey: "buddyWelcome2")
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                guard let self, !self.inQuietHour, Buddy.quietSecondsRange != nil else { return }
                self.say("A little company. Click my menu bar head for a breath, a thought, or a quiet sit.")
            }
        }

        // Someone who's had him a while learns about the new tricks once, from
        // him, a little after launch — not from a changelog they'll never read.
        let heardNews3 = preferences.bool(forKey: "buddyNews3")
        if !preferences.bool(forKey: "buddyNews3") {
            preferences.set(true, forKey: "buddyNews3")
            if returning {
                DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                    guard let self, !self.isBreathing, !self.bubble.isVisible, !self.inQuietHour,
                        Buddy.quietSecondsRange != nil else { return }
                    self.say(self.perchEnabled
                        ? "New: headphones on when your music plays."
                        : "New: headphones when your music plays, and I can stand on your windows. It’s in Settings.")
                }
            }
        }

        if !preferences.bool(forKey: "buddyNews4") {
            preferences.set(true, forKey: "buddyNews4")
            if returning, heardNews3 {  // one piece of news per launch
                DispatchQueue.main.asyncAfter(deadline: .now() + 40) { [weak self] in
                    guard let self, !self.isBreathing, !self.bubble.isVisible, !self.inQuietHour,
                        Buddy.quietSecondsRange != nil else { return }
                    self.say("New: pick me up and throw me. I land on my feet.")
                }
            }
        }

        // First run ever: say something soon, so a new user learns he talks
        // without waiting the usual several minutes for the first line.
        let firstRunKey = "buddyHasRun"
        if !preferences.bool(forKey: firstRunKey) {
            preferences.set(true, forKey: firstRunKey)
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
                guard let self, !self.isBreathing, !self.bubble.isVisible, !self.inQuietHour else { return }
                self.speakLine()
            }
        }

        renderCurrentFrame()
        window.orderFrontRegardless()

        // .common, not .default: a timer in the default mode stops while any
        // menu is open, which froze him mid-frame whenever you used the menu bar.
        let tickTimer = Timer(timeInterval: Self.tickInterval, repeats: true) {
            [weak self] _ in self?.tick()
        }
        RunLoop.main.add(tickTimer, forMode: .common)
        timer = tickTimer
        if isFocusing { request("meditate"); showCandle() }
        refreshOutfit()
        // Testing: RUBIN_GIF_OUT=<path> writes the shareable GIF at launch.
        if let path = ProcessInfo.processInfo.environment["RUBIN_GIF_OUT"] {
            log("gif \(writeGIF(to: URL(fileURLWithPath: path)) ? "written" : "failed")")
        }

        log("bundle=\(appDirectory.path) managed=\(isManagedInstall) v=\(localVersion)")
        if isManagedInstall {
            // Not at the instant of launch — logging in is busy enough already.
            let delay =
                Double(ProcessInfo.processInfo.environment["RUBIN_UPDATE_DELAY"] ?? "") ?? 45
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.checkForUpdates(userAsked: false)
            }
            updateTimer = Timer.scheduledTimer(
                withTimeInterval: Self.updateCheckInterval, repeats: true
            ) { [weak self] _ in self?.checkForUpdates(userAsked: false) }
        }
    }

    private func spriteSize() -> NSSize {
        NSSize(
            width: Double(sprites.pixelWidth) * pixel,
            height: Double(sprites.pixelHeight) * pixel)
    }

    // MARK: scale and displays

    /// Anchor the scale decision to the display under his origin, not to
    /// `window.screen`. `window.screen` is whichever display he *most overlaps*,
    /// and resizing changes the overlap — which on a mixed-DPI setup makes the
    /// choice flip back and forth forever.
    private static func screen(containing point: NSPoint?) -> NSScreen? {
        guard let point else { return nil }
        return NSScreen.screens.first { $0.frame.contains(point) }
    }

    private func anchorScreen() -> NSScreen? {
        Self.screen(containing: window.frame.origin) ?? window.screen ?? NSScreen.main
    }

    @objc private func screenChanged() {
        // setFrame below posts didChangeScreenNotification, which lands here
        // again. Without this guard that recursion is unbounded and the stack
        // gives out — a real crash when dragged between mixed-DPI displays.
        guard !adjustingScale else { return }
        let snapped = snappedPixelSize(scale: requestedScale, screen: anchorScreen())
        guard snapped != pixel else { return }

        adjustingScale = true
        defer { adjustingScale = false }
        pixel = snapped
        // Keep his feet where they are while the box around him changes.
        let old = window.frame
        let size = spriteSize()
        window.setFrame(
            NSRect(x: old.minX, y: old.minY, width: size.width, height: size.height), display: true)
        view.glowRadius = pixel * 1.6
        positionCandle()
    }

    /// A display being unplugged can leave him stranded off-screen. This rescue
    /// is temporary, so it deliberately does NOT overwrite the saved position —
    /// plug the display back in, relaunch, and he's where you left him.
    @objc private func screensRearranged() {
        screenChanged()
        guard !NSScreen.screens.contains(where: { $0.frame.intersects(window.frame) }) else {
            return
        }
        bringBack(persist: false)
    }

    private func applyScale(_ scale: Double) {
        requestedScale = scale
        preferences.set(scale, forKey: Self.scaleKey)
        let snapped = snappedPixelSize(scale: scale, screen: anchorScreen())
        adjustingScale = true
        defer { adjustingScale = false }
        pixel = snapped
        let old = window.frame
        let size = spriteSize()
        window.setFrame(
            NSRect(x: old.minX, y: old.minY, width: size.width, height: size.height), display: true)
        view.glowRadius = pixel * 1.6
        positionCandle()
        bubble.hide()
    }

    // MARK: position

    /// Bottom-right of the main screen, clear of the Dock.
    private func defaultOrigin(size: NSSize) -> NSPoint {
        let area = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(x: area.maxX - size.width - 24, y: area.minY + 24)
    }

    private static func storedOriginPoint() -> NSPoint? {
        guard
            let saved = preferences.dictionary(forKey: originKey) as? [String: Double],
            let x = saved["x"], let y = saved["y"]
        else { return nil }
        return NSPoint(x: x, y: y)
    }

    private func savedOrigin(size: NSSize) -> NSPoint {
        if let point = Self.storedOriginPoint(),
            // Only reuse it if that spot is still on a connected display.
            NSScreen.screens.contains(where: {
                $0.visibleFrame.intersects(NSRect(origin: point, size: size))
            })
        { return point }
        return defaultOrigin(size: size)
    }

    private func saveOrigin() {
        let origin = window.frame.origin
        preferences.set(
            ["x": Double(origin.x), "y": Double(origin.y)], forKey: Self.originKey)
    }

    // MARK: animation

    private var animation: Animation? {
        sprites.animations[currentAnimation] ?? sprites.animations["idle"]
    }

    /// Ask for an animation. Inserts a shades-up/shades-down gesture first when
    /// the target's shade position doesn't match where they currently are, and
    /// routes into and out of sitting through sitdown/standup.
    private func request(_ name: String) {
        guard let target = sprites.animations[name] else { return }
        // Mid-jump, mid-throw or held up in the air, the body is busy.
        // Whatever was asked for plays once he's back on his feet.
        if hop?.leaps == true || fling != nil || (isDragging && ["grabbed", "held"].contains(currentAnimation)) {
            afterHop = name
            return
        }
        // Out for a stroll: hop back to his spot first; this plays on landing.
        if stroll != nil {
            endStroll()
            jump(to: strollBase)
            if hop?.leaps == true {
                afterHop = name
                return
            }
        }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            var resting = name
            var visited = Set<String>()
            while let next = sprites.animations[resting]?.next, !visited.contains(next) {
                visited.insert(resting); resting = next
            }
            pendingTarget = nil
            play(resting)
            return
        }

        // The headphones come off before he does anything else, the same way
        // standup comes before anything that isn't sitting.
        if Self.musicStates.contains(currentAnimation), !Self.musicStates.contains(name),
            name != "unphones"
        {
            pendingTarget = name == "idle" ? nil : name  // unphones resolves to idle itself
            play("unphones")
            return
        }
        if currentAnimation == "phones", name == "groove" { return }  // already on the way

        // Leaving the floor: anything that isn't sitting goes through standup.
        if Self.sittingStates.contains(currentAnimation), !Self.sittingStates.contains(name),
            name != "standup"
        {
            sitReason = nil
            pendingTarget = name == "idle" ? nil : name  // standup resolves to idle itself
            play("standup")
            return
        }
        let here = sprites.animations[currentAnimation]?.shades ?? "down"

        // Taking the floor: meditating and sleeping always begin by sitting
        // down — and if the shades are up, they come down first rather than
        // teleporting.
        if name == "meditate" || name == "sleep", !Self.sittingStates.contains(currentAnimation) {
            if here == "up", let bridge = sprites.transition(from: "up", to: "down") {
                pendingTarget = name
                play(bridge)
            } else {
                // sitdown settles into meditate itself; a stale target must not hijack it
                pendingTarget = name == "meditate" ? nil : name
                play("sitdown")
            }
            return
        }

        if target.isTransition {
            // Asked to move the shades somewhere they already are — skip the
            // gesture and go straight to where it would have landed.
            if target.shades == here {
                if let next = target.next { play(next) }
                return
            }
        } else if target.shades != here,
            let bridge = sprites.transition(from: here, to: target.shades)
        {
            pendingTarget = name
            play(bridge)
            return
        }

        // Standing, shades down: now the headphones can go on — unless they
        // already are (landing a jump with them on).
        if name == "groove", !Self.musicStates.contains(currentAnimation) {
            pendingTarget = nil
            play("phones")
            return
        }

        pendingTarget = nil
        play(name)
    }

    /// Music changes the meaning of "nothing much is happening": with it
    /// playing, rest is the groove, and so is Claude working or finishing —
    /// that's in the menu bar. Claude needing you still takes the headphones off.
    private func withMusic(_ pose: String) -> String {
        grooveWanted && ["idle", "think", "stroke", "nod"].contains(pose) ? "groove" : pose
    }

    private func play(_ name: String) {
        guard sprites.animations[name] != nil else { return }
        if Buddy.debug {
            FileHandle.standardError.write("play \(currentAnimation) -> \(name)\n".data(using: .utf8)!)
        }
        currentAnimation = name
        frameIndex = 0
        ticksOnFrame = 0
        renderCurrentFrame()
    }

    private func tick() {
        ticksSinceStatePoll += 1
        if ticksSinceStatePoll >= Self.statePollTicks {
            ticksSinceStatePoll = 0
            pollState()
        }

        if Buddy.quietSecondsRange != nil {
            ticksUntilSpeaking -= 1
            if ticksUntilSpeaking <= 0 {
                if !bubble.isVisible && window.isVisible && !isBreathing && !inQuietHour && !isFocusing && companionWindow?.isVisible != true { speakLine() }
                scheduleNextLine()
            }
        }

        // Claude has been waiting on you a while: shades up, and after ctxWait
        // he says so — you're the decision now. Once per wait.
        if let since = waitingSince, !saidWaitingLine {
            let now = Date()
            if now.timeIntervalSince(since) >= Self.ctxWait, canSpeakContextual(now) {
                saidWaitingLine = true
                speakContextual(["noticing", "taste over technique"], at: now)
            }
        }

        ticksSincePresencePoll += 1
        if ticksSincePresencePoll >= Self.ticksPerSecond {
            ticksSincePresencePoll = 0
            pollSessions()
            pollFocus()
            refreshPanel()
            pollPresence()
            music.poll()
            minuteTicks += 1
            if minuteTicks >= 60 { minuteTicks = 0; refreshOutfit() }
        }

        // Idle fidgets. A gesture ends by returning to idle; a state event that
        // arrives mid-fidget takes over immediately (pollState clears the timer).
        if let until = fidgetUntil {
            if Date() >= until {
                fidgetUntil = nil
                // Only reel him back in if he's still doing the fidget. If a
                // breath, a Pose pick, or anything else took over meanwhile,
                // this timer has no business standing him back up.
                if ["stroke", "think", "glasses", "look", "glance", "adjust", "stretch", "tea", "glint"]
                    .contains(currentAnimation)
                {
                    request("idle")
                }
                scheduleNextFidget()
            }
        } else if currentAnimation == "idle", Date() >= nextFidgetAt, !isFocusing,
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            // Never the same gesture twice running — uniform draws clump, and
            // clumping is what reads as "he only ever does one thing."
            let pool = ["stroke", "think", "glasses", "glance", "adjust", "stretch", "tea", "glint"]
                .filter { $0 != lastFidget }
            if lastFidget != "stroll", Int.random(in: 0..<4) == 0, startStroll() {
                lastFidget = "stroll"
            } else if let gesture = pool.randomElement() {
                lastFidget = gesture
                fidgetUntil = Date().addingTimeInterval(.random(in: Self.fidgetLength))
                request(gesture)
            }
        }

        // Standing on windows: a look at the window list (about a millisecond)
        // twice a second, at once when you switch apps, five times a second
        // while a new window settles, and every tick while one is moving.
        ticksSincePerchPoll += 1
        let following = Date() < perchFastUntil || NSEvent.pressedMouseButtons & 1 != 0
        if perchEnabled, ticksSincePerchPoll >= (following ? 1 : perchCandidate != nil ? 6 : 15) {
            ticksSincePerchPoll = 0
            updatePerch()
        }
        stepHop()
        stepStroll()
        stepFling()
        stepGlow()
        stepCandle()
        if helpersWindow?.isVisible == true, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            helpersView.step()
        }

        // Moments in the groove: a cup pressed to the ear, a finger up, a sway.
        if currentAnimation != "groove", !Self.musicStates.contains(currentAnimation) {
            nextMomentAt = .distantFuture
        } else if nextMomentAt == .distantFuture {
            nextMomentAt = Date().addingTimeInterval(.random(in: 25...50))
        }
        if currentAnimation == "groove", Date() >= nextMomentAt,
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        {
            let pick = ["feel", "fingerup", "sway"].filter { $0 != lastMoment }.randomElement() ?? "sway"
            lastMoment = pick
            nextMomentAt = Date().addingTimeInterval(.random(in: 45...100))
            request(pick)
        }

        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let animation, !animation.frames.isEmpty else { return }
        ticksOnFrame += 1
        guard ticksOnFrame >= max(1, animation.frames[frameIndex].hold) else { return }

        ticksOnFrame = 0
        frameIndex += 1
        if frameIndex >= animation.frames.count {
            frameIndex = 0
            if let pending = pendingTarget {
                pendingTarget = nil
                // Through request(), not play(): the pending step may itself
                // need a bridge (standup into "look" must raise the shades).
                request(pending)
                return
            }
            if let next = animation.next {
                // A one-shot ending in idle goes back to whatever he should be
                // doing: Claude's state, the groove, the sit.
                if next == "idle" { request(restingPose()) } else { play(next) }
                return
            }
        }
        renderCurrentFrame()
    }

    // MARK: music

    private func musicChanged(_ playing: Bool) {
        log("music \(playing ? "playing" : "stopped")")
        let now = Date()
        guard playing else {
            musicStoppedAt = now
            if afterHop == "groove" { afterHop = nil }  // started and stopped mid-jump
            if Self.musicStates.contains(currentAnimation) || pendingTarget == "groove" {
                restoreAgentPose()
            }
            return
        }
        guard grooveEnabled, !isFocusing, !isBreathing else { return }
        // Claude needing you outranks the music; the groove starts once you've answered.
        guard !["glasses", "look"].contains(currentAnimation) else { return }
        cancelFidget()
        sitReason = nil
        request("groove")
        // Music back after a long silence: sometimes, a word about listening.
        if now.timeIntervalSince(musicStoppedAt) >= 30 * 60, Bool.random() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, self.canSpeakContextual(Date()) else { return }
                self.speakContextual(["listening"], at: Date())
            }
        }
    }

    /// Untick an app that keeps a sound channel open and isn't music.
    @objc private func toggleMusicSource(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? String else { return }
        music.setCounts(app, music.ignored.contains(app))
    }

    @objc private func toggleGroove() {
        preferences.set(!grooveEnabled, forKey: Self.grooveKey)
        if grooveEnabled { musicChanged(music.isPlaying) }
        else if Self.musicStates.contains(currentAnimation) { restoreAgentPose() }
    }

    // MARK: perching

    /// Where he stands on a window. On its top edge when there's headroom under
    /// the menu bar, `perchSpot` of the way along, clear of the rounded
    /// corners. A maximized window has none, so he goes inside it — to the
    /// top-right corner under the toolbar by default, well away from the
    /// bottom where you type, or wherever you last put him in that app.
    private func perchOrigin(on frame: NSRect, app: String) -> NSPoint? {
        let size = spriteSize()
        let corner = 30.0
        guard frame.width - corner * 2 > size.width else { return nil }
        let below = Double(sprites.baseline) * pixel
        let area = NSScreen.screens
            .first { $0.frame.contains(NSPoint(x: frame.midX, y: frame.maxY - 1)) }?.visibleFrame
        func onScreen(_ p: NSPoint) -> NSPoint {
            guard let area else { return p }
            return NSPoint(
                x: min(max(p.x, area.minX), area.maxX - size.width).rounded(),
                y: min(max(p.y, area.minY - below), area.maxY - size.height).rounded())
        }

        let onTop = frame.maxY - below
        if appSpots[app] == nil, let area, onTop + size.height <= area.maxY {
            let left = frame.minX + corner
            let right = frame.maxX - corner - size.width
            return onScreen(NSPoint(x: left + (right - left) * perchSpot, y: onTop))
        }
        let inside = insideRange(of: frame)
        let spot = appSpots[app] ?? [1, 1]
        return onScreen(NSPoint(
            x: inside.minX + inside.width * spot[0],
            y: inside.minY + inside.height * spot[1]))
    }

    /// The origins he can take inside a window: a margin all round, and the
    /// toolbar band at the top left clear.
    private func insideRange(of frame: NSRect) -> NSRect {
        let size = spriteSize()
        let margin = 16.0
        return NSRect(
            x: frame.minX + margin, y: frame.minY + margin,
            width: max(0, frame.width - margin * 2 - size.width),
            height: max(0, frame.height - margin - Self.toolbarBand - size.height))
    }

    private func updatePerch() {
        guard window.isVisible, !isDragging, hop == nil, fling == nil, Date() >= perchPauseUntil else { return }
        let id: CGWindowID
        let spot: NSPoint
        switch PerchTarget.current() {
        case .keep:
            return
        case .none:
            id = 0
            spot = savedOrigin(size: spriteSize())
            perchFrame = nil
            perchApp = nil
        case .window(let windowID, let frame, let app):
            guard let origin = perchOrigin(on: frame, app: app) else { return }
            id = windowID
            spot = origin
            perchFrame = frame
            perchApp = app
        }

        perchBase = spot
        if id == perchedOn {
            perchCandidate = nil
            // Same window, moved or resized under him: ride along, no jump —
            // a stroll in progress included.
            let here = NSPoint(x: spot.x + strollOffset, y: spot.y)
            if window.frame.origin != here {
                perchFastUntil = Date().addingTimeInterval(0.6)
                move(to: here)
            }
            return
        }
        // A different window. Give it a beat to settle before jumping.
        if perchCandidate?.id != id {
            perchCandidate = (id, Date())
            return
        }
        guard let since = perchCandidate?.since, Date().timeIntervalSince(since) >= 0.25 else { return }
        perchCandidate = nil
        perchedOn = id
        endStroll()
        jump(to: spot)
    }

    // MARK: strolls

    /// Where his spot is, for a stroll to start from and come back to.
    private var strollBase: NSPoint { (perchEnabled ? perchBase : nil) ?? strollHome }

    /// Off along the edge he's standing on, 40-120 points, toward the side
    /// with room. False if there's nowhere to go.
    private func startStroll() -> Bool {
        guard stroll == nil, hop == nil, fling == nil, !isDragging, window.isVisible,
            !isFocusing, !isBreathing, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        else { return false }
        strollHome = window.frame.origin
        let base = strollBase
        let size = spriteSize()
        let below = Double(sprites.baseline) * pixel
        // The stretch of edge he can walk: the window's top edge, the inside of a
        // window, or the screen — and never off the screen.
        var lane: (low: Double, high: Double)
        if perchEnabled, perchedOn != 0, let frame = perchFrame {
            lane = abs(base.y - (frame.maxY - below)) < 1
                ? (frame.minX + 30, frame.maxX - 30 - size.width)  // on its top edge
                : (insideRange(of: frame).minX, insideRange(of: frame).maxX)
        } else {
            let area = Self.screen(containing: base)?.visibleFrame ?? .zero
            lane = (area.minX + 8, area.maxX - 8 - size.width)
        }
        if let area = Self.screen(containing: base)?.visibleFrame {
            lane = (max(lane.low, area.minX), min(lane.high, area.maxX - size.width))
        }
        let distance = Double.random(in: 40...120)
        let room = (left: base.x - lane.low, right: lane.high - base.x)
        let goRight: Bool
        switch (room.left >= distance, room.right >= distance) {
        case (true, true): goRight = Bool.random()
        case (false, true): goRight = true
        case (true, false): goRight = false
        default: return false
        }
        cancelFidget()
        stroll = Stroll(target: goRight ? distance : -distance)
        view.mirrored = !goRight
        play("walk")
        return true
    }

    /// A walking pace — about 30 points a second at his default size — out,
    /// a look around, and back.
    private func stepStroll() {
        guard var walk = stroll else { return }
        if let until = walk.pauseUntil {
            guard Date() >= until else { return }
            walk.pauseUntil = nil
            walk.returning = true
            walk.target = 0
            stroll = walk
            view.mirrored = strollOffset > 0
            play("walk")
            return
        }
        let step = 10 * pixel / Double(Self.ticksPerSecond)
        let remaining = walk.target - strollOffset
        if abs(remaining) <= step {
            strollOffset = walk.target
            if walk.returning {
                endStroll()
                request(restingPose())
                scheduleNextFidget()
            } else {
                walk.pauseUntil = Date().addingTimeInterval(.random(in: 1.4...2.6))
                stroll = walk
                view.mirrored = false
                play("glance")
            }
        } else {
            strollOffset += remaining > 0 ? step : -step
        }
        let base = strollBase
        move(to: NSPoint(x: (base.x + strollOffset).rounded(), y: base.y))
    }

    private func endStroll() {
        guard stroll != nil else { return }
        stroll = nil
        strollOffset = 0
        view.mirrored = false
    }

    // MARK: picked up and thrown

    private func pickedUp() {
        endStroll()
        sitReason = nil  // whatever sit this was, it's over
        if isBreathing { cancelBreath(standUp: false) }
        heldWithPhones = Self.musicStates.contains(currentAnimation)
        afterHop = nil
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { play("grabbed") }
    }

    /// Let go mid-swing: he flies, tumbling, under gravity, off the sides of
    /// the screen, until he comes down on the window he lives on or the bottom
    /// of the screen. Script it too: `state.sh fling 1400 900`.
    private func throwHim(_ velocity: CGVector) {
        let speed = hypot(velocity.dx, velocity.dy)
        let scale = speed > 3200 ? 3200 / speed : 1
        endStroll()
        cancelHop()
        fling = Fling(
            position: window.frame.origin,
            velocity: CGVector(dx: velocity.dx * scale, dy: velocity.dy * scale),
            phones: heldWithPhones || Self.musicStates.contains(currentAnimation))
        log("thrown \(Int(velocity.dx)),\(Int(velocity.dy))")
    }

    private func stepFling() {
        guard var flight = fling else { return }
        let now = Date()
        let dt = min(0.05, now.timeIntervalSince(flight.last))
        flight.last = now
        flight.velocity.dy -= 2600 * dt
        let size = window.frame.size
        let below = Double(sprites.baseline) * pixel
        var next = NSPoint(
            x: flight.position.x + flight.velocity.dx * dt,
            y: flight.position.y + flight.velocity.dy * dt)
        let center = NSPoint(x: flight.position.x + size.width / 2, y: flight.position.y + size.height / 2)
        let area = (Self.screen(containing: center) ?? window.screen ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        // Off the walls and the ceiling, losing some speed each time.
        if next.x < area.minX { next.x = area.minX; flight.velocity.dx = abs(flight.velocity.dx) * 0.55 }
        if next.x + size.width > area.maxX {
            next.x = area.maxX - size.width
            flight.velocity.dx = -abs(flight.velocity.dx) * 0.55
        }
        if next.y + size.height > area.maxY {
            next.y = area.maxY - size.height
            flight.velocity.dy = -abs(flight.velocity.dy) * 0.3
        }
        // Coming down onto the top of his window, or the bottom of the screen.
        var ground: Double?
        let feetBefore = flight.position.y + below
        let feetNow = next.y + below
        if perchEnabled, let frame = perchFrame, flight.velocity.dy < 0,
            feetBefore >= frame.maxY - 1, feetNow <= frame.maxY,
            next.x + size.width / 2 > frame.minX, next.x + size.width / 2 < frame.maxX
        {
            ground = frame.maxY
        } else if feetNow <= area.minY {
            ground = area.minY
        } else if now.timeIntervalSince(flight.started) > 4 {
            ground = feetNow  // never fly forever
        }
        if let ground {
            fling = nil
            move(to: NSPoint(x: next.x.rounded(), y: (ground - below).rounded()))
            landedFromThrow(onWindowTop: perchFrame.map { abs(ground - $0.maxY) < 1 } ?? false,
                            phones: flight.phones)
            return
        }
        // Tumbling forward in the direction he's going, a quarter at a time.
        flight.spin += flight.velocity.dx * dt / (pixel * 9)
        let quarter = ((Int(flight.spin.rounded(.down)) % 4) + 4) % 4
        let age = now.timeIntervalSince(flight.started)
        show(flight.phones ? "flip-phones" : "flip", frame: age < 0.1 ? 0 : 1 + quarter)
        flight.position = next
        fling = flight
        move(to: NSPoint(x: next.x.rounded(), y: next.y.rounded()))
    }

    private func landedFromThrow(onWindowTop: Bool, phones: Bool) {
        play(phones ? "land-phones" : "land")
        pendingTarget = afterHop ?? restingPose()
        afterHop = nil
        perchPauseUntil = Date().addingTimeInterval(1.4)  // dust himself off first
        guard perchEnabled else { return saveOrigin() }
        if onWindowTop, let frame = perchFrame {
            // Landed on his window's top edge: that's where he stands now.
            let span = frame.width - 60 - window.frame.width
            if span > 0 {
                perchSpot = min(1, max(0, (window.frame.minX - frame.minX - 30) / span))
                preferences.set(perchSpot, forKey: Self.perchSpotKey)
            }
            if let app = perchApp { appSpots[app] = nil; preferences.set(appSpots, forKey: Self.appSpotsKey) }
        }
        perchedOn = nil  // look again — and jump back to his spot if this isn't it
    }

    // MARK: glow, candle, outfit

    /// While Claude works he glows a little, breathing in and out — through
    /// the groove too, so the music never hides that work is happening.
    private func stepGlow() {
        ticksSinceGlow += 1
        guard ticksSinceGlow >= 3 else { return }
        ticksSinceGlow = 0
        var target: CGFloat = 0
        if claudeWorking, window.isVisible {
            let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let phase = Date().timeIntervalSinceReferenceDate * 2 * .pi / 2.6
            target = still ? 0.5 : CGFloat(0.42 + 0.22 * sin(phase))
        }
        guard abs(target - view.glow) > 0.01 else { return }
        view.glow = target
        view.needsDisplay = true
    }

    private func showCandle() {
        if candleWindow == nil {
            let candle = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                styleMask: .borderless, backing: .buffered, defer: false)
            candle.isOpaque = false
            candle.backgroundColor = .clear
            candle.hasShadow = false
            candle.ignoresMouseEvents = true
            candle.level = .floating
            candle.collectionBehavior = [.canJoinAllSpaces, .stationary]
            candle.contentView = candleView
            candleWindow = candle
        }
        guard let candle = candleWindow, sprites.animations["candle"] != nil else { return }
        positionCandle()
        candleFrame = 0
        candleView.image = sprites.animations["candle"]?.frames.first?.image
        candleView.needsDisplay = true
        if candle.parent == nil { window.addChildWindow(candle, ordered: .below) }
        candle.orderFront(nil)
    }

    /// Just to his right, on the same ground. A child window, so it moves
    /// with him wherever he goes.
    private func positionCandle() {
        guard let candle = candleWindow else { return }
        let size = spriteSize()
        candle.setFrame(
            NSRect(x: window.frame.minX + 14 * pixel, y: window.frame.minY,
                   width: size.width, height: size.height), display: true)
    }

    private func hideCandle() {
        guard let candle = candleWindow else { return }
        window.removeChildWindow(candle)
        candle.orderOut(nil)
    }

    private func stepCandle() {
        guard let candle = candleWindow, candle.isVisible,
            let frames = sprites.animations["candle"]?.frames, !frames.isEmpty,
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        else { return }
        candleTicks += 1
        guard candleTicks >= frames[candleFrame % frames.count].hold else { return }
        candleTicks = 0
        candleFrame = (candleFrame + 1) % frames.count
        candleView.image = frames[candleFrame].image
        candleView.needsDisplay = true
    }

    /// The calendar's outfit, if any: a witch's hat the last week of October,
    /// a Santa hat around Christmas, a party hat for New Year's, a beanie the
    /// rest of the winter. RUBIN_DATE=YYYY-MM-DD pretends it's another day.
    static func seasonalOutfit(on date: Date) -> String? {
        let parts = Calendar.current.dateComponents([.month, .day], from: date)
        switch (parts.month ?? 0, parts.day ?? 0) {
        case (10, 25...31): return "witch"
        case (12, 20...26): return "santa"
        case (12, 31), (1, 1): return "party"
        case (12, _), (1, _), (2, _): return "beanie"
        default: return nil
        }
    }

    private static var today: Date {
        if let fake = ProcessInfo.processInfo.environment["RUBIN_DATE"] {
            let format = DateFormatter()
            format.dateFormat = "yyyy-MM-dd"
            if let date = format.date(from: fake) { return date }
        }
        return Date()
    }

    private func refreshOutfit() {
        let choice = outfitChoice
        let wearing = choice == "seasonal" ? Self.seasonalOutfit(on: Self.today) : choice == "none" ? nil : choice
        guard wearing != outfit else { return }
        outfit = wearing
        renderCurrentFrame()
    }

    @objc private func setOutfit(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? String else { return }
        preferences.set(choice, forKey: Self.outfitKey)
        refreshOutfit()
    }

    private func move(to point: NSPoint) {
        window.setFrameOrigin(point)
        bubble.follow(speechFrame, screen: window.screen)
    }

    /// A ballistic arc from here to there: linear across, a parabola up and
    /// down. Longer jumps take longer and go higher, within limits. A real
    /// jump charges up first and spins in the air; a short one just hops.
    private func jump(to point: NSPoint) {
        let from = window.frame.origin
        let distance = hypot(point.x - from.x, point.y - from.y)
        guard distance >= 8,  // a nudge, not a journey
            window.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        else {
            move(to: point)
            return
        }
        // With the headphones on there's only the full jump; a short way, he glides.
        let phones = Self.musicStates.contains(currentAnimation)
        let leaps = Self.leapingPoses.contains(currentAnimation) && !isBreathing && !isFocusing
            && (!phones || distance >= Self.chargedJumpFrom)
        let charged = leaps && distance >= Self.chargedJumpFrom
        log("\(charged ? "jump" : leaps ? "hop" : "glide") from \(from) to \(point) [\(currentAnimation)]")
        // The charge runs to its glint; the last frame is held until liftoff.
        let chargeTicks = (sprites.animations["charge"]?.frames.dropLast().reduce(0) { $0 + $1.hold } ?? 0) + 2
        let windUp = charged ? Double(chargeTicks) / 30 : leaps ? 4.0 / 30 : 0
        let duration = charged ? min(1.0, 0.5 + distance / 2200) : min(0.6, 0.3 + distance / 1500)
        let loops = sprites.animations[currentAnimation]?.next == nil
        hop = Hop(
            from: from, to: point, start: Date().addingTimeInterval(windUp),
            duration: duration,
            height: charged ? min(170, 60 + distance * 0.15) : min(150, 24 + distance * 0.14),
            leaps: leaps, charged: charged,
            spins: max(1, Int((duration / 0.45).rounded())),
            rightward: point.x >= from.x,
            phones: phones,
            resume: leaps && loops && currentAnimation != "idle" ? currentAnimation : nil)
        if leaps {
            // Straight to the jump: nothing should bridge into it. Anything
            // already queued waits for the landing.
            afterHop = pendingTarget
            pendingTarget = nil
            play(charged ? (phones ? "charge-phones" : "charge") : "leap")
        }
    }

    private func stepHop() {
        guard var jump = hop else { return }
        let t = Date().timeIntervalSince(jump.start) / jump.duration
        guard t >= 0 else { return }  // still winding up
        if !jump.launched {
            jump.launched = true
            hop = jump
            if jump.charged { leaveBurst(at: window.frame) }
        }
        guard t < 1 else {
            hop = nil
            move(to: jump.to)
            let next = afterHop ?? jump.resume
            afterHop = nil
            if jump.leaps {
                play(jump.charged ? (jump.phones ? "land-phones" : "land") : "touchdown")
                pendingTarget = next  // the landing first, then this
            } else if let next {
                request(next)
            }
            return
        }
        if jump.charged {
            // Up with his arms raised, then tucked and turning a quarter at a
            // time — forward, in the direction of travel — upright as he lands.
            let quarters = jump.spins * 4
            let spin = min(quarters, Int((t - 0.12) / 0.88 * Double(quarters + 1)))
            let turn = jump.rightward ? spin % 4 : (4 - spin % 4) % 4
            show(jump.phones ? "flip-phones" : "flip", frame: t < 0.12 ? 0 : 1 + turn)
        }
        move(to: NSPoint(
            x: (jump.from.x + (jump.to.x - jump.from.x) * t).rounded(),
            y: (jump.from.y + (jump.to.y - jump.from.y) * t + jump.height * 4 * t * (1 - t)).rounded()))
    }

    /// Hold a particular frame, for motion the app drives itself.
    private func show(_ name: String, frame: Int) {
        guard let animation = sprites.animations[name], animation.frames.indices.contains(frame),
            currentAnimation != name || frameIndex != frame
        else { return }
        currentAnimation = name
        frameIndex = frame
        ticksOnFrame = 0
        renderCurrentFrame()
    }

    /// A burst of sparks and dust where he took off, in a window of its own
    /// that plays once and goes.
    private func leaveBurst(at rect: NSRect) {
        guard let frames = sprites.animations["puff"]?.frames, !frames.isEmpty else { return }
        let effect = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        effect.isOpaque = false
        effect.backgroundColor = .clear
        effect.hasShadow = false
        effect.level = .floating
        effect.ignoresMouseEvents = true
        effect.collectionBehavior = [.canJoinAllSpaces, .stationary]
        let view = SpriteView(frame: NSRect(origin: .zero, size: rect.size))
        effect.contentView = view
        effects.append(effect)
        var at = 0.0
        for frame in frames {
            DispatchQueue.main.asyncAfter(deadline: .now() + at) {
                view.image = frame.image
                view.needsDisplay = true
                effect.orderFrontRegardless()
            }
            at += Double(frame.hold) / 30
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + at) { [weak self] in
            effect.orderOut(nil)
            self?.effects.removeAll { $0 === effect }
        }
    }

    /// Picked up mid-jump: drop the jump where he is, back on his feet.
    private func cancelHop() {
        guard let jump = hop else { return }
        hop = nil
        let next = afterHop ?? jump.resume
        afterHop = nil
        if jump.leaps { request(withMusic(next ?? "idle")) }
    }

    /// Let go after a drag. Standing on windows: dropped on a window's top
    /// edge, he stands on top of that app's windows, at that point along the
    /// edge; dropped inside a window, that spot is his in that app. Otherwise
    /// it's his new spot on the desktop.
    private func dropped() {
        guard perchEnabled, perchedOn != 0, let frame = perchFrame, let app = perchApp else {
            saveOrigin()
            return
        }
        let me = window.frame
        let feet = me.minY + Double(sprites.baseline) * pixel
        let corner = 30.0
        if abs(feet - frame.maxY) < 40, me.midX > frame.minX, me.midX < frame.maxX {
            let span = frame.width - corner * 2 - me.width
            if span > 0 {
                perchSpot = min(1, max(0, (me.minX - frame.minX - corner) / span))
                preferences.set(perchSpot, forKey: Self.perchSpotKey)
            }
            appSpots[app] = nil
        } else if frame.contains(NSPoint(x: me.midX, y: me.midY)) {
            let inside = insideRange(of: frame)
            appSpots[app] = [
                inside.width > 0 ? min(1, max(0, (me.minX - inside.minX) / inside.width)) : 1,
                inside.height > 0 ? min(1, max(0, (me.minY - inside.minY) / inside.height)) : 1,
            ]
        }
        preferences.set(appSpots, forKey: Self.appSpotsKey)
        perchedOn = nil  // look again, and go to it
    }

    @objc private func togglePerch() {
        preferences.set(!perchEnabled, forKey: Self.perchKey)
        perchedOn = nil
        perchCandidate = nil
        if !perchEnabled { jump(to: savedOrigin(size: spriteSize())) }
    }

    private func renderCurrentFrame() {
        guard let animation, frameIndex < animation.frames.count else { return }
        view.image = animation.frames[frameIndex].image(wearing: outfit)
        view.needsDisplay = true
        snapshot()
    }

    /// His window as speech sees it: the top trimmed to his head, unless a hat
    /// is using the headroom.
    private var speechFrame: NSRect {
        var frame = window.frame
        if outfit == nil { frame.size.height -= Double(sprites.headroom - 1) * pixel }
        return frame
    }

    /// RUBIN_SNAPSHOTS=<dir>: every frame he shows, as drawn (glow, mirroring
    /// and all), written as a PNG. For checking his look without a screen
    /// recording permission.
    private static let snapshotDirectory = ProcessInfo.processInfo.environment["RUBIN_SNAPSHOTS"]
    private var snapshotCount = 0
    private func snapshot() {
        guard let directory = Self.snapshotDirectory, snapshotCount < 2000,
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        snapshotCount += 1
        let name = String(format: "%04d-%@-%d%@.png", snapshotCount, currentAnimation, frameIndex,
                          view.mirrored ? "-m" : "")
        try? rep.representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
    }

    // MARK: Claude Code state

    private func pollState() {
        guard
            let attrs = try? FileManager.default.attributesOfItem(atPath: stateFile.path),
            let stamp = attrs[.modificationDate] as? Date
        else { return }
        guard stamp != lastStateStamp else { return }
        lastStateStamp = stamp

        guard let raw = try? String(contentsOf: stateFile, encoding: .utf8) else { return }
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Not an animation: "breathe" in the state file starts a guided breath,
        // so hooks and scripts can offer one ("state.sh breathe").
        if name == "breathe" {
            if !isBreathing {
                cancelFidget()
                takeABreath()
            }
            return
        }
        // Also not an animation: "say <text>" borrows his voice — the quietest
        // notification endpoint on the machine. Local input from the user's own
        // scripts; capped so a runaway payload can't wallpaper the screen, and
        // never over a guided breath.
        if name.hasPrefix("say ") {
            let text = String(name.dropFirst(4))
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .prefix(140)
            guard !text.isEmpty, !isBreathing, !inQuietHour, !isFocusing else { return }
            lastSaid = String(text)
            if Buddy.debug {
                FileHandle.standardError.write("say: \(text)\n".data(using: .utf8)!)
            }
            window.orderFrontRegardless()
            bubble.show(String(text), over: speechFrame, pixel: pixel, screen: window.screen)
            return
        }
        // Two more words that aren't animations: "stroll" sends him for a walk,
        // "fling <dx> <dy>" throws him (points per second, up is positive).
        if name == "stroll" {
            if currentAnimation == "idle" { _ = startStroll() }
            return
        }
        // And "sit": the 25-minute quiet sit, candle and all (again to end it).
        if name == "sit" {
            toggleFocus()
            return
        }
        if name.hasPrefix("fling ") {
            let parts = name.split(separator: " ").dropFirst().compactMap { Double($0) }
            if parts.count == 2, !isFocusing, !isBreathing {
                heldWithPhones = Self.musicStates.contains(currentAnimation)
                throwHim(CGVector(dx: parts[0], dy: parts[1]))
            }
            return
        }
        guard !name.isEmpty, sprites.animations[name] != nil else { return }
        noteStateEvent(name)
        guard !isFocusing, !isBreathing else { return }
        // Seated for a long run: more of the same work is not a reason to stand.
        // Anything that ISN'T the same work (nod, glasses, idle) still is.
        if sitReason == "long", ["think", "stroke"].contains(name) { return }
        let pose = withMusic(name == "nod" && lastRunWasLong ? "proud" : name)
        // Re-triggering what's already playing would just make it stutter — and
        // a repeat that matches the pending target would hard-cut the bridge
        // that's currently carrying him there.
        guard pose != currentAnimation, pose != pendingTarget, pose != afterHop else { return }
        request(pose)
    }

    /// Contextual bookkeeping, run on every state-file event (even repeats).
    private func noteStateEvent(_ name: String) {
        let now = Date()
        if now.timeIntervalSince(lastStateEvent) > Self.ctxGap { activeSince = now }
        lastStateEvent = now

        // Real activity trumps fidgeting: cancel any gesture in flight. But the
        // re-arm depends on what the event MEANS — work coming in pushes the
        // next gesture out; coming to rest invites one soon.
        fidgetUntil = nil
        if name == "nod" || name == "idle" {
            nextFidgetAt = now.addingTimeInterval(.random(in: Self.fidgetAfterRest))
        } else {
            scheduleNextFidget()
        }

        if name == "glasses" || name == "look" || name == "knock" {
            if waitingSince == nil {
                waitingSince = now
                saidWaitingLine = false
            }
        } else {
            waitingSince = nil
        }

        // Track how long one unbroken run of work has been going. Waiting
        // states (glasses/look) pause nothing — a permission prompt mid-task
        // is still the same task.
        let longRun = busySince.map { now.timeIntervalSince($0) >= Self.longTaskAfter } ?? false
        switch name {
        case "think", "stroke":
            if busySince == nil { busySince = now }
        case "nod", "idle":
            busySince = nil
        default:
            break
        }

        // A finished turn sometimes earns a Finishing line — but only sometimes,
        // and never twice inside the cooldown. Every Claude turn ends with a
        // Stop, and a buddy that comments on all of them stops being listened to.
        // The exception: a LONG run ending always deserves the word, cooldown or
        // not — if you waited half an hour for it, he has something to say.
        if name == "nod" { lastRunWasLong = longRun }
        if name == "nod", longRun, canSpeakIgnoringCooldown() {
            speakContextual(["finishing"], at: now)
        } else if name == "nod", canSpeakContextual(now), Int.random(in: 0..<3) == 0 {
            speakContextual(["finishing"], at: now)
        } else if now.timeIntervalSince(activeSince) >= Self.ctxStretch, canSpeakContextual(now) {
            speakContextual(["stepping away"], at: now)
            activeSince = now  // the two-hour clock restarts after he says it
        }
    }

    /// The gate for lines important enough to skip the cooldown — still never
    /// in Silent mode, over another bubble, mid-breath, or while hidden.
    private func canSpeakIgnoringCooldown() -> Bool {
        Buddy.quietSecondsRange != nil && window.isVisible && !bubble.isVisible && !isBreathing && !isFocusing && companionWindow?.isVisible != true
            && !inQuietHour
    }

    // MARK: speech

    private func scheduleNextLine() {
        guard let range = Buddy.quietSecondsRange else { return }
        ticksUntilSpeaking = Int.random(in: range) * Self.ticksPerSecond
    }

    private func scheduleNextFidget() {
        nextFidgetAt = Date().addingTimeInterval(.random(in: Self.fidgetEvery))
    }

    /// For anything that takes over the body deliberately: forget the fidget in
    /// flight so its return-to-idle timer can't yank the new pose away.
    private func cancelFidget() {
        fidgetUntil = nil
        scheduleNextFidget()
    }

    /// Re-read on every line so edits to lines.txt land without a restart.
    private func lines() -> [String] {
        guard let raw = try? String(contentsOf: linesFile, encoding: .utf8) else {
            return Self.fallbackLines
        }
        let parsed = raw.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        return parsed.isEmpty ? Self.fallbackLines : parsed
    }

    /// Stable across launches, unlike hashValue (which is seeded per-process).
    /// FNV-1a; collisions would only mean a harmless extra reshuffle.
    private static func stableHash(_ s: String) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in s.utf8 {
            h ^= UInt64(b)
            h = h &* 0x0000_0100_0000_01B3
        }
        return String(h, radix: 16)
    }

    private func noteSpoken(_ line: String) {
        lastSaid = line
        preferences.set(line, forKey: "buddyLastThought")
        recentLines.append(line)
        if recentLines.count > Self.recentCap {
            recentLines.removeFirst(recentLines.count - Self.recentCap)
        }
        preferences.set(recentLines, forKey: Self.recentKey)
    }

    /// Deals from a shuffled deck rather than picking independently, so all of
    /// them play before any repeats — including across restarts. Reshuffles
    /// when lines.txt changes.
    private func speakLine() {
        let all = lines()
        let hash = Self.stableHash(all.joined(separator: "\n"))
        if !deckRestored {
            deckRestored = true
            if preferences.string(forKey: Self.deckSourceKey) == hash,
                let saved = preferences.stringArray(forKey: Self.deckKey),
                !saved.isEmpty
            {
                lineBag = saved
                bagSourceHash = hash
            }
        }
        if lineBag.isEmpty || hash != bagSourceHash {
            bagSourceHash = hash
            lineBag = all.shuffled()
        }
        guard let line = lineBag.popLast() else { return }
        preferences.set(lineBag, forKey: Self.deckKey)
        preferences.set(hash, forKey: Self.deckSourceKey)
        if Buddy.debug {
            FileHandle.standardError.write("deck: \(lineBag.count) left\n".data(using: .utf8)!)
        }
        noteSpoken(line)
        bubble.show(line, over: speechFrame, pixel: pixel, screen: window.screen)
    }

    /// lines.txt grouped by its `# ── Theme ──` headers, keyed lowercase.
    /// Re-parsed on use, same as lines(), so edits land live.
    private func lineGroups() -> [String: [String]] {
        guard let raw = try? String(contentsOf: linesFile, encoding: .utf8) else { return [:] }
        var groups: [String: [String]] = [:]
        var current = ""
        for rawLine in raw.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("#") {
                if line.contains("──") {
                    let name = line
                        .replacingOccurrences(of: "#", with: "")
                        .replacingOccurrences(of: "─", with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty { current = name.lowercased() }
                }
                continue
            }
            if !line.isEmpty { groups[current, default: []].append(line) }
        }
        return groups
    }

    /// The break nudge. CGEventSource's idle clock is public API and needs no
    /// permissions — it reports time since input, never what was typed.
    private static let inputTypes: [CGEventType] = [
        .keyDown, .mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel,
    ]

    static func isNight(_ now: Date) -> Bool {
        let hour = Calendar.current.component(.hour, from: now)
        return hour >= Self.nightWindow.start || hour < Self.nightWindow.end
    }

    private static let greetDayKey = "buddyGreetDay"
    /// A gap in your activity this long makes the next activity an "arrival" —
    /// the thing a morning greeting is actually about.
    static var arrivalGap: TimeInterval = 4 * 60 * 60
    /// A gap this long — a trip, a weekend off the grid — is a return, and
    /// gets its own words instead of the ordinary morning line.
    static var returnGap: TimeInterval = 3 * 24 * 60 * 60
    /// The week's-end line: first quiet moment at or after this hour, this
    /// weekday (Calendar numbering, Sunday = 1, so Friday = 6). Once a week.
    static var weekEndWeekday = 6
    static var weekEndHour = 17

    /// Wall clock of the last poll that saw you active. Persisted (throttled),
    /// because the return greeting has to know how long you were gone across
    /// the restart that being gone usually involves.
    private var lastActiveAt: Date? = {
        let t = preferences.double(forKey: "buddyLastActive")
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }()
    private static let lastActiveKey = "buddyLastActive"
    private static let weekEndKey = "buddyWeekEnd"
    private var activePollsSinceSave = 0
    /// Wall clock of the previous poll, whatever it saw. A large gap here means
    /// the Mac was asleep — polls don't run while it sleeps.
    private var lastPollAt = Date()

    private func pollPresence() {
        guard !isFocusing else { return }
        let now = Date()
        // The machine sleeping IS a break, but the idle clock can't see it:
        // wake the Mac after eight hours and the very first poll reports
        // idle≈0 (you just touched the keyboard), so the away-branch below
        // never runs and yesterday's activeSeconds would still be on the books.
        if now.timeIntervalSince(lastPollAt) >= Self.breakReset {
            activeSeconds = 0
        }
        lastPollAt = now

        let idle = Self.inputTypes
            .map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }
            .min() ?? .infinity

        if idle < 60 {
            activeSeconds += 1

            // You're back from being away: he finishes nothing, he just gets
            // up. Only for away-sits — a night sit means he's sitting WITH
            // you, and any other sit is yours (or a task's) to end.
            if sitReason == "away", Self.sittingStates.contains(currentAnimation), !isBreathing {
                sitReason = nil
                request("idle")
            }
            // Asleep: you're back, so he wakes — up, and a long stretch.
            if sitReason == "asleep", currentAnimation == "sleep" {
                sitReason = nil
                request("stretch")
            }

            // An arrival is activity after a real gap (or the first since
            // launch) — NOT the date flipping at midnight under your hands.
            let gap = lastActiveAt.map { now.timeIntervalSince($0) }
            if gap.map({ $0 >= Self.arrivalGap }) ?? true { greetTheMorning(after: gap ?? 0) }
            lastActiveAt = now
            activePollsSinceSave += 1
            if activePollsSinceSave >= 60 {   // once a minute is plenty for a three-day question
                activePollsSinceSave = 0
                preferences.set(now.timeIntervalSince1970, forKey: Self.lastActiveKey)
            }
            greetTheWeekEnd(now)

            // The break nudge belongs here, while you're present — firing it
            // into an empty room both wasted the line and reset the clock.
            if activeSeconds >= Self.breakEvery, canSpeakContextual(now) {
                speakContextual(["the world"], at: now)
                activeSeconds = 0
            }
        } else {
            if idle >= Self.breakReset {
                activeSeconds = 0  // you took a real break; the clock restarts
            }
            // Nobody's here. He has his own practice.
            if idle >= Self.meditateAfter, currentAnimation == "idle" {
                sitReason = "away"
                request("meditate")
            }
            // Late, and nobody's been here a while: he nods off where he sits.
            if Self.isNight(now), idle >= Self.sleepAfter, !isFocusing,
                currentAnimation == "idle" || (currentAnimation == "meditate" && ["away", "night"].contains(sitReason))
            {
                sitReason = "asleep"
                request("sleep")
            }
        }

        // Late: idle becomes the seated pose — he sits with you, not at you.
        // Events still stand him up (the sit-exit bridge handles it), and he
        // settles back down when things go quiet again.
        if Self.isNight(now), currentAnimation == "idle", fidgetUntil == nil, !isBreathing {
            sitReason = "night"
            request("meditate")
        } else if !Self.isNight(now), sitReason == "night" || sitReason == "asleep",
            Self.sittingStates.contains(currentAnimation), !isBreathing
        {
            sitReason = nil
            request("idle")  // morning: back on his feet
        }

        // Claude has been at ONE task a long time: stroking on loop for forty
        // minutes reads as manic. He sits down and keeps watch instead.
        if let since = busySince, ["think", "stroke"].contains(currentAnimation),
            now.timeIntervalSince(since) >= Self.longTaskAfter
        {
            sitReason = "long"
            request("meditate")
        }

        // A busy pose with no state event for this long is a dead session —
        // Claude Code crashed or the terminal was killed, so no Stop ever came.
        // He shouldn't work the beard (or keep a seated vigil) for a ghost.
        if now.timeIntervalSince(lastStateEvent) >= Self.busyStaleAfter {
            if ["think", "stroke"].contains(currentAnimation) {
                busySince = nil
                request("idle")
            } else if sitReason == "long" {
                busySince = nil
                sitReason = nil
                request("idle")
            }
        }
    }

    /// One line for your first arrival of the day, leaning toward beginnings.
    /// The day is only marked once he actually says it, so a blocked attempt
    /// (bubble up, cooldown) retries on a later poll instead of skipping a day.
    /// `gap` is how long you'd been away. Past `returnGap` it stops being a
    /// morning and becomes a return, which has its own things to say.
    private func greetTheMorning(after gap: TimeInterval) {
        let day = ISO8601DateFormatter.string(
            from: Date(), timeZone: .current,
            formatOptions: [.withFullDate])
        guard preferences.string(forKey: Self.greetDayKey) != day else { return }
        let now = Date()
        guard canSpeakContextual(now) else { return }
        preferences.set(day, forKey: Self.greetDayKey)
        let groups = gap >= Self.returnGap ? ["return"] : ["beginnings and endings", "practice"]
        speakContextual(groups, at: now)
    }

    /// Late on a Friday, the first moment he's idle and you're there: one line
    /// about the week being over. Once per week; a busy Friday evening that
    /// never goes quiet simply gets none.
    private func greetTheWeekEnd(_ now: Date) {
        let cal = Calendar.current
        guard cal.component(.weekday, from: now) == Self.weekEndWeekday,
              cal.component(.hour, from: now) >= Self.weekEndHour,
              currentAnimation == "idle", pendingTarget == nil else { return }
        let week = "\(cal.component(.yearForWeekOfYear, from: now))-W\(cal.component(.weekOfYear, from: now))"
        guard preferences.string(forKey: Self.weekEndKey) != week,
              canSpeakContextual(now) else { return }
        preferences.set(week, forKey: Self.weekEndKey)
        speakContextual(["week's end"], at: now)
    }

    private func canSpeakContextual(_ now: Date) -> Bool {
        Buddy.quietSecondsRange != nil && window.isVisible && !bubble.isVisible && !isFocusing && companionWindow?.isVisible != true
            && !isBreathing  // never interject between "Hold…" and "Out…"
            && !inQuietHour
            && now.timeIntervalSince(lastContextual) >= Self.ctxCooldown
    }

    /// A line from the named theme groups — the moment picks the theme. Falls
    /// back to the whole deck if the groups aren't in the file any more.
    private func speakContextual(_ groupNames: [String], at now: Date) {
        let groups = lineGroups()
        let pool = groupNames.flatMap { groups[$0] ?? [] }
        let full = pool.isEmpty ? lines() : pool
        // Prefer lines he hasn't said lately. The pools are small, so when
        // everything in one has been said recently, saying the least-recent
        // beats going silent — but never the same-day déjà vu of pure chance.
        let fresh = full.filter { !recentLines.contains($0) }
        let line: String?
        if !fresh.isEmpty {
            line = fresh.randomElement()
        } else {
            line = full.min { a, b in
                (recentLines.lastIndex(of: a) ?? -1) < (recentLines.lastIndex(of: b) ?? -1)
            }
        }
        guard let line else { return }
        if Buddy.debug {
            FileHandle.standardError.write("ctx \(groupNames): \(line)\n".data(using: .utf8)!)
        }
        noteSpoken(line)
        bubble.show(line, over: speechFrame, pixel: pixel, screen: window.screen)
        lastContextual = now
        // He just spoke; push the random line back out so they don't stack.
        scheduleNextLine()
    }

    // MARK: updates

    private var autoUpdateEnabled: Bool {
        preferences.object(forKey: Self.autoUpdateKey) as? Bool ?? true
    }

    private func log(_ message: String) {
        guard Buddy.debug else { return }
        FileHandle.standardError.write("\(message)\n".data(using: .utf8)!)
    }

    /// True from announcing an update until its installer reports failure.
    /// (Success kills this process, so there is no "success" transition.)
    private var updateInFlight = false
    /// A version whose install already failed once — retried silently on later
    /// checks, never re-announced. "New version. Updating." every six hours
    /// while nothing changes is worse than no updater at all.
    private var announcedFailedVersion: String?

    private func checkForUpdates(userAsked: Bool) {
        log(
            "update check: asked=\(userAsked) auto=\(autoUpdateEnabled) "
                + "managed=\(isManagedInstall) local=\(localVersion)")
        guard userAsked || (autoUpdateEnabled && isManagedInstall) else {
            log("update check: skipped")
            return
        }
        guard !updateInFlight else { return }
        // Never yank him out from under a guided breath; the next check gets it.
        if (isBreathing || isFocusing), !userAsked { return }
        Updater.fetchLatest { [weak self] remote in
            guard let self else { return }
            self.log("update check: remote=\(remote ?? "nil")")
            guard let remote else {
                if userAsked { self.say("Couldn't reach the update server.") }
                return
            }
            guard Updater.isNewer(remote, than: self.localVersion) else {
                if userAsked { self.say("You're on the latest. \(self.localVersion)") }
                return
            }
            guard self.isManagedInstall else {
                if userAsked {
                    self.say(self.isHomebrew
                        ? "\(remote) is out. brew upgrade rick"
                        : Bundle.main.bundleURL.pathExtension == "app"
                        ? "\(remote) is out. Visit rick-buddy.netlify.app to update."
                        : "\(remote) is out. Developer build — git pull.")
                }
                return
            }
            guard !self.updateInFlight else { return }
            self.updateInFlight = true
            if userAsked || self.announcedFailedVersion != remote {
                self.say("New version, \(remote). Updating.")
            }
            // Let the bubble land before the installer stops us.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                Updater.runInstaller { message in
                    guard let self else { return }
                    self.updateInFlight = false
                    // Tell the user once per broken version; retries stay silent.
                    let alreadyAnnounced = self.announcedFailedVersion == remote
                    self.announcedFailedVersion = remote
                    self.log("update failed for \(remote)")
                    if userAsked || !alreadyAnnounced { self.say(message) }
                }
            }
        }
    }

    /// Say something specific, rather than a line from the deck.
    private func say(_ text: String) {
        window.orderFrontRegardless()
        bubble.show(text, over: speechFrame, pixel: pixel, screen: window.screen)
    }

    // MARK: guided breath

    /// A slow minute together: he sits, and the bubble paces four rounds of
    /// 4-4-6. No streaks, no history, no reminder to do it again.
    @objc func takeABreath() {
        if isBreathing {
            cancelBreath(standUp: true)
            return
        }
        finishFocus(announce: false)
        cancelFidget()
        window.orderFrontRegardless()  // a hidden Rick pacing breaths is just noise
        request("meditate")
        var at = 1.6  // let him get seated first
        var steps: [(String, Double)] = []
        for _ in 0..<4 { steps += [("In…", 4), ("Hold…", 4), ("Out…", 6)] }
        for (text, length) in steps {
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.bubble.show(
                    text, over: self.speechFrame, pixel: self.pixel,
                    screen: self.window.screen, duration: length - 0.4)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + at, execute: work)
            breathWork.append(work)
            at += length
        }
        let done = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.breathWork.removeAll()
            self.restoreAgentPose()  // back to the current session, without chatter
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + at + 0.5, execute: done)
        breathWork.append(done)
    }

    private func cancelBreath(standUp: Bool) {
        guard isBreathing else { return }
        breathWork.forEach { $0.cancel() }
        breathWork.removeAll()
        bubble.hide()
        if standUp { restoreAgentPose() }
    }

    // MARK: companion panel, quiet sits, and thoughts

    private var sessionTitle: String {
        guard let session = sessions.first else { return (hooksWired || codexHooksWired) ? "Waiting for session activity" : "Keeping you company" }
        switch session.effectivePhase(at: Date().timeIntervalSince1970) {
        case "waiting": return "\(session.agentName) needs you"
        case "working": return "\(session.agentName) is working"
        case "ready": return "Ready for your review"
        case "unknown": return "Check your \(session.agentName) session"
        default: return "\(session.agentName) is connected"
        }
    }

    private func pollSessions() {
        let directory = stateFile.deletingLastPathComponent().appendingPathComponent("sessions")
        let files = (try? FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let paths = Set(files.filter { $0.pathExtension == "json" }.map(\.path))
        sessionCache = sessionCache.filter { paths.contains($0.key) }
        for file in files where file.pathExtension == "json" {
            guard let stamp = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { continue }
            if sessionCache[file.path]?.0 == stamp { continue }
            guard let data = try? Data(contentsOf: file), data.count < 8192,
                  let session = try? JSONDecoder().decode(AgentSession.self, from: data) else {
                sessionCache.removeValue(forKey: file.path); continue
            }
            sessionCache[file.path] = (stamp, session)
        }
        let all = sessionCache.values.map { $0.1 }
        let now = Date().timeIntervalSince1970
        sessions = AgentSession.ordered(all, at: now, acknowledged: acknowledged)
        claudeWorking = sessions.contains { $0.effectivePhase(at: now) == "working" }
        reactToTurns(all)
        updateHelpers()
        let currentIDs = Set(all.map(\.id))
        acknowledged = acknowledged.filter { currentIDs.contains($0.key) }
        let signature = sessions.first.map { "\($0.id):\($0.effectivePhase(at: now)):\($0.updated)" } ?? "none"
        guard signature != lastSessionEvent else { return }
        lastSessionEvent = signature
        guard let first = sessions.first else {
            waitingSince = nil; busySince = nil
            if !isFocusing && !isBreathing { request(withMusic("idle")) }
            return
        }
        var event = agentPose(first)
        // A new permission request: a knock on the glass, once, and which
        // project is asking. Other waits just get the shades up.
        let knockKey = "\(first.id):\(first.phaseSince)"
        if event == "glasses", first.detail == "Permission requested", knockKey != knockedFor {
            knockedFor = knockKey
            if !isDragging, hop == nil, fling == nil,
                !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            {
                event = "knock"
            }
            if canSpeakIgnoringCooldown() {
                say("\(first.agentName)’s asking you something in \(first.project).")
            }
        }
        noteStateEvent(event)
        guard !isFocusing, !isBreathing else { return }
        let pose = withMusic(event == "nod" && lastRunWasLong ? "proud" : event)
        if pose != currentAnimation && pose != pendingTarget && pose != afterHop { request(pose) }
    }

    /// A command failed: a wince. The first success after failures: a fist
    /// pump. Once per event, spaced out, and only when he's free to — not
    /// mid-sit, mid-breath, asleep, in the air or in the groove.
    private func reactToTurns(_ all: [AgentSession]) {
        var wince = false
        var pump = false
        for session in all {
            let failed = session.failedAt ?? 0
            let recovered = session.recoveredAt ?? 0
            if let seen = seenTurns[session.id] {
                if failed > seen.failed { wince = true }
                if recovered > seen.recovered { pump = true }
            }
            seenTurns[session.id] = (failed, recovered)  // first sight: history, not news
        }
        seenTurns = seenTurns.filter { id, _ in all.contains { $0.id == id } }
        guard wince || pump, window.isVisible, !isFocusing, !isBreathing, !isDragging,
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            hop == nil, fling == nil,
            !Self.musicStates.contains(currentAnimation), !Self.sittingStates.contains(currentAnimation)
        else { return }
        let now = Date()
        let reaction: String
        if pump, now.timeIntervalSince(lastPump) > 60 {
            reaction = "fistpump"
            lastPump = now
        } else if wince, now.timeIntervalSince(lastWince) > 25 {
            reaction = "wince"
            lastWince = now
        } else { return }
        cancelFidget()
        request(reaction)
    }

    private func agentPose(_ session: AgentSession) -> String {
        switch session.effectivePhase(at: Date().timeIntervalSince1970) {
        case "waiting": return "glasses"
        case "working": return session.event == "UserPromptSubmit" ? "think" : "stroke"
        case "ready": return "nod"
        default: return "idle"
        }
    }

    /// What he should be doing when nothing in particular is happening: the
    /// sit, Claude's state (a finished turn's nod is already done), or the groove.
    private func restingPose() -> String {
        if isFocusing { return "meditate" }
        let pose = sessions.first.map(agentPose) ?? "idle"
        return withMusic(pose == "nod" ? "idle" : pose)
    }

    private func restoreAgentPose() {
        request(restingPose())
    }

    @objc private func openCompanion() {
        // Wait for a right-click settings menu to finish dismissing.
        DispatchQueue.main.async { [weak self] in self?.presentCompanion() }
    }

    private func presentCompanion() {
        log("open companion")
        if companionWindow?.isVisible == true { companionWindow?.close(); return }
        guard let button = statusItem?.button else { return }
        if companionPanel == nil {
            let panel = CompanionPanel()
            panel.icon = sprites.animations["idle"]?.frames.first?.image(wearing: outfit)
            panel.onAction = { [weak self] action in self?.performCompanionAction(action) }
            panel.onResize = { [weak self] in self?.resizeCompanion() }
            companionPanel = panel
            _ = panel.view
        }
        if lastSaid.isEmpty { speakLine() }
        panelNotice = ""
        refreshPanel(force: true)
        NSApp.activate(ignoringOtherApps: true)
        guard let content = companionPanel else { return }
        content.view.layoutSubtreeIfNeeded()
        if companionWindow == nil {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: CompanionPanel.width, height: 520),
                styleMask: [.titled, .closable], backing: .buffered, defer: false)
            panel.title = "Rick"
            panel.isReleasedWhenClosed = false
            panel.level = .floating
            panel.contentViewController = content
            companionWindow = panel
        }
        if let panel = companionWindow {
            panel.setContentSize(NSSize(width: CompanionPanel.width, height: content.view.fittingSize.height))
            let area = (button.window?.screen ?? NSScreen.main)?.visibleFrame ?? .zero
            let anchor = button.window?.frame.midX ?? area.maxX
            panel.setFrameOrigin(NSPoint(x: min(max(area.minX + 12, anchor - panel.frame.width / 2), area.maxX - panel.frame.width - 12),
                y: area.maxY - panel.frame.height - 12))
            panel.makeKeyAndOrderFront(nil)
        }
    }

    private func performCompanionAction(_ action: String) {
        switch action {
        case "focus": toggleFocus()
        case "breath": takeABreath()
        case "quiet": toggleQuietHour()
        case "keep": keepThought()
        case "picture": copyThoughtPicture()
        case "saved": companionWindow?.close(); showSavedThoughts()
        case "whatsnew": companionWindow?.close(); presentWelcome()
        case let go where go.hasPrefix("go:"):
            let id = String(go.dropFirst(3))
            if let host = sessions.first(where: { $0.id == id })?.host, takeMeThere(host) {
                companionWindow?.close()
            }
        case "review":
            for session in sessions where session.phase == "ready" { acknowledged[session.id] = session.updated }
            preferences.set(acknowledged, forKey: "buddyReviewed")
            pollSessions()
        case "settings":
            companionWindow?.close()
            if let button = statusItem?.button {
                buildMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY), in: button)
            }
        default: break
        }
        refreshPanel()
    }

    private func refreshPanel(force: Bool = false) {
        let now = Date().timeIntervalSince1970
        let phase = sessions.first?.effectivePhase(at: now)
        let title: String
        switch phase {
        case "waiting": title = " Needs you"
        case "ready": title = " Ready"
        case "working": title = " Working"
        case "unknown": title = " Check session"
        default: title = ""
        }
        statusItem?.button?.title = showStatusLabel ? title : ""
        statusItem?.button?.toolTip = "Rick · \(sessionTitle)"
        guard let panel = companionPanel, force || companionWindow?.isVisible == true else { return }
        var model = PanelModel()
        model.status = sessionHeadline
        model.statusPhase = phase
        let pose = phase == "waiting" ? "look" : phase == "working" ? "think" : "idle"
        model.pose = sprites.animations[pose]?.frames.first?.image(wearing: outfit)
        model.version = localVersion
        model.sessions = sessions
        model.now = now
        for host in Set(sessions.compactMap(\.host)) where hostNameCache[host] == nil {
            hostNameCache[host] = appName(host)
        }
        model.hostNames = hostNameCache
        model.emptyHint = codexHooksWired
            ? "Open a new session after trusting Rick’s hooks in Codex /hooks."
            : hooksWired ? "Open a new Claude Code session to see its status here."
            : "Works on his own. Connect Claude Code or Codex in Settings."
        model.thought = lastSaid
        model.thoughtKept = !lastSaid.isEmpty && keptThoughts.contains(lastSaid)
        model.focusing = isFocusing
        model.focusMinutesLeft = focusUntil.map { Int(ceil($0.timeIntervalSinceNow / 60)) } ?? 0
        model.breathing = isBreathing
        model.quiet = inQuietHour
        model.canClearReady = sessions.contains { $0.phase == "ready" }
        model.notice = panelNotice
        panel.update(model)
    }

    /// The panel's status line: who, what, and where.
    private var sessionHeadline: String {
        let now = Date().timeIntervalSince1970
        guard let session = sessions.first else { return sessionTitle }
        let working = sessions.filter { $0.effectivePhase(at: now) == "working" }.count
        switch session.effectivePhase(at: now) {
        case "waiting": return "\(session.agentName) needs you in \(session.project)"
        case "working": return working > 1 ? "\(working) sessions working" : "\(session.agentName) is working in \(session.project)"
        case "ready": return "\(session.project) is ready for review"
        default: return sessionTitle
        }
    }

    /// Keeps the panel's top edge where it was as rows come and go.
    private func resizeCompanion() {
        guard let panel = companionWindow, panel.isVisible, let content = companionPanel else { return }
        let target = panel.frameRect(forContentRect: NSRect(
            x: 0, y: 0, width: CompanionPanel.width, height: content.view.fittingSize.height))
        var frame = panel.frame
        frame.origin.y += frame.height - target.height
        frame.size = target.size
        panel.setFrame(frame, display: true)
    }

    // MARK: take me there (2.0)

    private func appName(_ bundleID: String) -> String? {
        if let name = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.localizedName {
            return name
        }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?
            .deletingPathExtension().lastPathComponent
    }

    /// An agent is waiting on you, and its session said which app it runs in:
    /// a click on him goes there.
    private func takeMeToWaitingSession() -> Bool {
        let now = Date().timeIntervalSince1970
        guard let session = sessions.first, session.effectivePhase(at: now) == "waiting",
            let host = session.host
        else { return false }
        return takeMeThere(host)
    }

    @discardableResult
    private func takeMeThere(_ bundleID: String) -> Bool {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            if #available(macOS 14.0, *) {
                _ = running.activate()
            } else {
                _ = running.activate(options: [.activateIgnoringOtherApps])
            }
            return true
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return false }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        return true
    }

    // MARK: helpers (2.0)

    /// Subagents running across every live session.
    private var totalHelpers: Int {
        let now = Date().timeIntervalSince1970
        return sessions.filter { $0.effectivePhase(at: now) != "unknown" }.reduce(0) { $0 + $1.helperCount }
    }

    private func updateHelpers() {
        let count = window.isVisible ? totalHelpers : 0
        helpersView.count = count
        guard count > 0, !helpersView.frames.isEmpty else {
            if let helpers = helpersWindow, helpers.isVisible {
                window.removeChildWindow(helpers)
                helpers.orderOut(nil)
            }
            return
        }
        if helpersWindow == nil {
            let helpers = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                styleMask: .borderless, backing: .buffered, defer: false)
            helpers.isOpaque = false
            helpers.backgroundColor = .clear
            helpers.hasShadow = false
            helpers.ignoresMouseEvents = true
            helpers.level = .floating
            helpers.collectionBehavior = [.canJoinAllSpaces, .stationary]
            helpers.contentView = helpersView
            helpersWindow = helpers
        }
        positionHelpers()
        if let helpers = helpersWindow, helpers.parent == nil {
            window.addChildWindow(helpers, ordered: .below)
            helpers.orderFront(nil)
        }
    }

    /// Beside him on the same ground: to his left, or his right when the
    /// screen's edge is too close.
    private func positionHelpers() {
        guard let helpers = helpersWindow else { return }
        helpersView.pixel = pixel
        let width = max(1, helpersView.neededWidth)
        let area = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        // His canvas has a couple of empty pixels either side.
        let left = window.frame.minX + 2 * pixel - width
        helpersView.growsLeft = left >= area.minX || window.frame.maxX + width > area.maxX
        let x = helpersView.growsLeft ? left : window.frame.maxX - 2 * pixel
        let frame = NSRect(x: x, y: window.frame.minY, width: width, height: spriteSize().height)
        if helpers.frame != frame { helpers.setFrame(frame, display: true) }
    }

    // MARK: welcome (2.0)

    @objc private func presentWelcome() {
        newsPending = false
        if let existing = welcomeWindow, existing.isVisible {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let welcome = WelcomePanel()
        welcome.icon = (sprites.animations["wave"] ?? sprites.animations["idle"])?.frames.first?.image(wearing: outfit)
        welcome.returning = !welcomeIsFirstRun
        welcomeIsFirstRun = false
        let home = FileManager.default.homeDirectoryForCurrentUser
        var choices: [WelcomePanel.Choice] = []
        if hooksWired || FileManager.default.fileExists(atPath: home.appendingPathComponent(".claude").path) {
            choices.append(.init(id: "claude", title: "Follow Claude Code",
                                 note: "Status, helpers and knocks. Never your prompts or code."))
        }
        if codexHooksWired || FileManager.default.fileExists(atPath: home.appendingPathComponent(".codex").path) {
            choices.append(.init(id: "codex", title: "Follow Codex", note: "Then trust his hooks in Codex /hooks."))
        }
        choices.append(.init(id: "perch", title: "Stand on your window", note: ""))
        choices.append(.init(id: "groove", title: "Headphones when music plays", note: ""))
        if isManagedInstall { choices.append(.init(id: "login", title: "Start at login", note: "")) }
        welcome.choices = choices
        welcome.isOn = { [weak self] id in self?.welcomeState(id) ?? false }
        welcome.onToggle = { [weak self] id, on in
            guard let self, self.welcomeState(id) != on else { return }
            switch id {
            case "claude": self.toggleFollowClaude()
            case "codex": self.toggleFollowCodex()
            case "perch": self.togglePerch()
            case "groove": self.toggleGroove()
            case "login": self.toggleLoginItem()
            default: break
            }
        }
        welcome.onDone = { [weak self] in self?.welcomeWindow?.close() }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: WelcomePanel.width, height: 600),
            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.contentViewController = welcome
        panel.setContentSize(NSSize(width: WelcomePanel.width, height: welcome.view.fittingSize.height))
        panel.center()
        welcomeWindow = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, !isFocusing, !isBreathing {
            request("wave")
        }
    }

    private func welcomeState(_ id: String) -> Bool {
        switch id {
        case "claude": return hooksWired
        case "codex": return codexHooksWired
        case "perch": return perchEnabled
        case "groove": return grooveEnabled
        case "login": return LoginItem.isEnabled
        default: return false
        }
    }

    // MARK: beta updates (2.0)

    @objc private func toggleBeta() {
        let beta = Updater.branch != "beta"
        if beta {
            try? "beta".write(to: Updater.channelFile, atomically: true, encoding: .utf8)
        } else {
            try? FileManager.default.removeItem(at: Updater.channelFile)
        }
        say(beta ? "Beta updates on. New things arrive a little early." : "Back to regular updates.")
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            self?.checkForUpdates(userAsked: false)
        }
    }

    /// Installed with Homebrew: brew does the updating.
    private var isHomebrew: Bool {
        let path = appDirectory.resolvingSymlinksInPath().path
        return path.contains("/Cellar/rick/") || path.contains("/opt/rick/")
    }

    @objc private func toggleFocus() {
        if focusUntil != nil { finishFocus(announce: false); return }
        cancelBreath(standUp: false)
        cancelFidget()
        focusUntil = Date().addingTimeInterval(ProcessInfo.processInfo.environment["RUBIN_CTX_FAST"] == "1" ? 12 : 25 * 60)
        preferences.set(focusUntil!.timeIntervalSince1970, forKey: "buddyFocusUntil")
        window.orderFrontRegardless()
        request("meditate")
        showCandle()
        say("Just this one thing. I’ll sit with you.")
    }

    private func pollFocus() {
        if let until = focusUntil, until <= Date() { finishFocus(announce: true) }
    }

    private func finishFocus(announce: Bool) {
        guard focusUntil != nil else { return }
        focusUntil = nil
        preferences.removeObject(forKey: "buddyFocusUntil")
        hideCandle()
        restoreAgentPose()
        scheduleNextLine(); scheduleNextFidget()
        if announce && window.isVisible && !inQuietHour && Buddy.quietSecondsRange != nil {
            say("That was a little space for the work. Take a breath.")
        }
    }

    @objc private func keepThought() {
        guard !lastSaid.isEmpty else { return }
        var thoughts = keptThoughts
        if !thoughts.contains(lastSaid) { thoughts.insert(lastSaid, at: 0); keptThoughts = thoughts }
        panelNotice = "Saved on this Mac."
        refreshPanel()
    }

    private func thoughtPicture(_ text: String) -> NSImage {
        let image = NSImage(size: NSSize(width: 1000, height: 650))
        image.lockFocus()
        PAPER.setFill(); NSRect(x: 0, y: 0, width: 1000, height: 650).fill()
        let quote = "“\(text)”" as NSString
        var fontSize: CGFloat = 38
        while fontSize > 16 {
            let font = NSFont(name: "Georgia", size: fontSize) ?? .systemFont(ofSize: fontSize)
            let height = quote.boundingRect(with: NSSize(width: 690, height: 2000),
                options: [.usesLineFragmentOrigin], attributes: [.font: font]).height
            if height <= 330 { break }
            fontSize -= 2
        }
        let font = NSFont(name: "Georgia", size: fontSize) ?? .systemFont(ofSize: fontSize)
        quote.draw(in: NSRect(x: 80, y: 210, width: 710, height: 330),
                   withAttributes: [.font: font, .foregroundColor: INK])
        if let sprite = sprites.animations["idle"]?.frames.first?.image(wearing: outfit) {
            let tall = 104 * sprite.size.height / max(1, sprite.size.width)
            sprite.draw(in: NSRect(x: 810, y: 90, width: 104, height: tall),
                from: .zero, operation: .sourceOver, fraction: 1,
                respectFlipped: false, hints: [.interpolation: NSImageInterpolation.none.rawValue])
        }
        ("A little company for the work." as NSString).draw(at: NSPoint(x: 80, y: 112),
            withAttributes: [.font: NSFont.systemFont(ofSize: 20), .foregroundColor: INK])
        ("rick-buddy.netlify.app" as NSString).draw(at: NSPoint(x: 80, y: 78),
            withAttributes: [.font: NSFont.systemFont(ofSize: 17), .foregroundColor: INK.withAlphaComponent(0.7)])
        image.unlockFocus()
        return image
    }

    private func copyPicture(_ text: String) {
        let image = thoughtPicture(text)
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(png, forType: .png)
        NSPasteboard.general.setData(tiff, forType: .tiff)
        panelNotice = "Picture copied. Paste it wherever you like."
    }

    /// A few seconds of him on paper for sharing: breathing, the glint, the
    /// charge, a spinning jump, the landing, a fist in the air. In whatever he's
    /// wearing.
    @objc private func saveGIF() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Rick.gif"
        panel.allowedContentTypes = [.gif]
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        say(writeGIF(to: url) ? "Saved. Share me around." : "Couldn’t make that one.")
    }

    @discardableResult
    func writeGIF(to url: URL) -> Bool {
        let scale = 6
        let lift = 22  // rows of sky above him, for the jump
        let width = sprites.pixelWidth * scale
        let height = (sprites.pixelHeight + lift) * scale
        var steps: [(image: NSImage, hold: Int, up: Int)] = []
        func add(_ name: String, holdCap: Int = 60) {
            for frame in sprites.animations[name]?.frames ?? [] {
                steps.append((frame.image(wearing: outfit), min(frame.hold, holdCap), 0))
            }
        }
        add("idle"); add("idle"); add("glint")
        add("charge", holdCap: 8)
        if let flip = sprites.animations["flip"]?.frames, flip.count == 5 {
            for i in 0...9 {
                let t = Double(i) / 9
                let up = Int((4 * Double(lift - 2) * t * (1 - t)).rounded())
                steps.append((flip[i == 0 ? 0 : 1 + i % 4].image(wearing: outfit), 2, up))
            }
        }
        add("land"); add("fistpump"); add("idle")

        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.gif.identifier as CFString, steps.count, nil)
        else { return false }
        CGImageDestinationSetProperties(destination, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0],
        ] as CFDictionary)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        for step in steps {
            guard let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                let sprite = step.image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            else { return false }
            context.setFillColor(PAPER.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.interpolationQuality = .none
            context.draw(sprite, in: CGRect(
                x: 0, y: step.up * scale,
                width: sprites.pixelWidth * scale, height: sprites.pixelHeight * scale))
            guard let frame = context.makeImage() else { return false }
            CGImageDestinationAddImage(destination, frame, [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: Double(step.hold) / 30],
            ] as CFDictionary)
        }
        return CGImageDestinationFinalize(destination)
    }

    @objc private func copyThoughtPicture() {
        guard !lastSaid.isEmpty else { return }
        copyPicture(lastSaid)
    }

    @objc private func showSavedThoughts() {
        if savedWindow == nil {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 460),
                styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            panel.title = "Saved thoughts"
            panel.isReleasedWhenClosed = false
            panel.minSize = NSSize(width: 360, height: 260)
            panel.center()
            savedWindow = panel
        }
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let stack = NSStackView()
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 18
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = stack
        stack.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        let thoughts = keptThoughts
        if thoughts.isEmpty {
            stack.addArrangedSubview(NSTextField(wrappingLabelWithString: "A thought worth keeping will find you. Choose Keep This Thought in Rick’s panel."))
        }
        for (index, thought) in thoughts.enumerated() {
            let label = NSTextField(wrappingLabelWithString: thought)
            label.font = NSFont(name: "Georgia", size: 17) ?? .systemFont(ofSize: 17)
            label.isSelectable = true
            stack.addArrangedSubview(label)
            label.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true
            let row = NSStackView()
            for (title, action) in [("Copy text", #selector(copySaved(_:))), ("Copy picture", #selector(pictureSaved(_:))), ("Remove", #selector(removeSaved(_:)))] {
                let button = NSButton(title: title, target: self, action: action)
                button.tag = index; button.bezelStyle = .rounded
                row.addArrangedSubview(button)
            }
            stack.addArrangedSubview(row)
        }
        savedWindow?.contentView = scroll
        NSApp.activate(ignoringOtherApps: true)
        savedWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func copySaved(_ sender: NSButton) {
        guard keptThoughts.indices.contains(sender.tag) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(keptThoughts[sender.tag], forType: .string)
        sender.title = "Copied"
    }
    @objc private func pictureSaved(_ sender: NSButton) {
        guard keptThoughts.indices.contains(sender.tag) else { return }
        copyPicture(keptThoughts[sender.tag]); sender.title = "Copied"
    }
    @objc private func removeSaved(_ sender: NSButton) {
        var thoughts = keptThoughts
        guard thoughts.indices.contains(sender.tag) else { return }
        thoughts.remove(at: sender.tag); keptThoughts = thoughts
        showSavedThoughts(); refreshPanel()
    }
    @objc private func setTextSize(_ sender: NSMenuItem) {
        preferences.set(sender.tag, forKey: "buddyTextSize")
        bubble.hide()
    }
    @objc private func toggleStatusLabel() {
        preferences.set(!showStatusLabel, forKey: "buddyShowStatus")
        refreshPanel()
    }

    // MARK: menu bar

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let icon = sprites.menuIcon {
            item.button?.image = icon
        } else {
            item.button?.title = "R"
        }
        item.button?.toolTip = "Rick"
        let menu = NSMenu()
        menu.delegate = self  // rebuilt on open so the check marks are current
        item.button?.target = self
        item.button?.action = #selector(openCompanion)
        statusItem = item
    }

    /// NSMenuDelegate — rebuild just before it's shown.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusItem?.menu else { return }
        menu.removeAllItems()
        for item in buildMenu().items.map({ $0.copy() as! NSMenuItem }) {
            menu.addItem(item)
        }
    }

    private func item(_ title: String, _ action: Selector, on: Bool = false, tag: Int = 0)
        -> NSMenuItem
    {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.state = on ? .on : .off
        item.tag = tag
        return item
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()

        menu.addItem(item("Open Companion", #selector(openCompanion)))
        menu.addItem(item("What’s New in 2.0", #selector(presentWelcome)))
        menu.addItem(item(isFocusing ? "End Our Sit" : "Sit with Me · 25 Minutes", #selector(toggleFocus)))
        menu.addItem(item("Saved Thoughts", #selector(showSavedThoughts)))
        menu.addItem(.separator())
        menu.addItem(
            item(window.isVisible ? "Hide Rick" : "Show Rick", #selector(toggleVisible)))
        menu.addItem(item("Bring Him Back", #selector(bringBackAndShow)))
        menu.addItem(item("Stand on Your Window", #selector(togglePerch), on: perchEnabled))
        menu.addItem(item("Headphones with Music", #selector(toggleGroove), on: grooveEnabled))
        let sources = music.heardApps  // ignored ones included, so they can be ticked back in
        if grooveEnabled, !sources.isEmpty {
            let sourceMenu = NSMenu()
            for app in sources.sorted() {
                let name = NSRunningApplication.runningApplications(withBundleIdentifier: app).first?.localizedName
                    ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: app)?
                        .deletingPathExtension().lastPathComponent
                    ?? app
                let entry = item(name, #selector(toggleMusicSource(_:)), on: !music.ignored.contains(app))
                entry.representedObject = app
                sourceMenu.addItem(entry)
            }
            let sourceItem = NSMenuItem(title: "Music From", action: nil, keyEquivalent: "")
            sourceItem.submenu = sourceMenu
            menu.addItem(sourceItem)
        }
        let outfitMenu = NSMenu()
        let inSeason = Self.seasonalOutfit(on: Self.today).flatMap { id in Self.outfitNames.first { $0.0 == id }?.1 }
        let choices = [("seasonal", inSeason.map { "Seasonal (\($0) now)" } ?? "Seasonal"), ("none", "None")]
            + Self.outfitNames
        for (index, (id, title)) in choices.enumerated() {
            if index == 2 { outfitMenu.addItem(.separator()) }
            let entry = item(title, #selector(setOutfit(_:)), on: outfitChoice == id)
            entry.representedObject = id
            outfitMenu.addItem(entry)
        }
        let outfitItem = NSMenuItem(title: "Outfit", action: nil, keyEquivalent: "")
        outfitItem.submenu = outfitMenu
        menu.addItem(outfitItem)
        menu.addItem(.separator())

        let sizeMenu = NSMenu()
        for (i, choice) in Self.sizeChoices.enumerated() {
            sizeMenu.addItem(
                item(
                    choice.0, #selector(setSize(_:)),
                    on: abs(choice.1 - requestedScale) < 0.01, tag: i))
        }
        let sizeItem = NSMenuItem(title: "Size", action: nil, keyEquivalent: "")
        sizeItem.submenu = sizeMenu
        menu.addItem(sizeItem)

        let textMenu = NSMenu()
        for size in [13, 15, 18, 22] {
            let current = preferences.integer(forKey: "buddyTextSize")
            textMenu.addItem(item("\(size) pt", #selector(setTextSize(_:)),
                on: size == (current == 0 ? 15 : current), tag: size))
        }
        let textItem = NSMenuItem(title: "Text Size", action: nil, keyEquivalent: "")
        textItem.submenu = textMenu; menu.addItem(textItem)
        menu.addItem(item("Show Agent Status in Menu Bar", #selector(toggleStatusLabel), on: showStatusLabel))
        let chatterMenu = NSMenu()
        for (i, choice) in Self.chatterChoices.enumerated() {
            chatterMenu.addItem(
                item(
                    choice.0, #selector(setChatter(_:)),
                    on: choice.1 == Buddy.quietSecondsRange, tag: i))
        }
        let chatterItem = NSMenuItem(title: "Chatter", action: nil, keyEquivalent: "")
        chatterItem.submenu = chatterMenu
        menu.addItem(chatterItem)

        if inQuietHour {
            let left = max(1, Int(quietUntil.timeIntervalSinceNow / 60) + 1)
            menu.addItem(item("End Quiet (\(left)m left)", #selector(toggleQuietHour), on: true))
        } else {
            menu.addItem(item("Quiet for an Hour", #selector(toggleQuietHour)))
        }

        let poseMenu = NSMenu()
        for name in sprites.animations.keys.sorted() where sprites.animations[name]?.isInternal != true {
            let entry = item(
                name.capitalized, #selector(selectAnimation(_:)), on: name == currentAnimation)
            entry.representedObject = name
            poseMenu.addItem(entry)
        }
        let poseItem = NSMenuItem(title: "Pose", action: nil, keyEquivalent: "")
        poseItem.submenu = poseMenu
        menu.addItem(poseItem)

        if !lastSaid.isEmpty {
            // Clickable: copies the full line. People share these — make it easy.
            let shown = lastSaid.count > 58 ? lastSaid.prefix(57) + "…" : Substring(lastSaid)
            let said = item(
                "He said: \u{201C}\(shown)\u{201D} — copy", #selector(copyLastSaid))
            menu.addItem(said)
        }
        menu.addItem(item("Keep This Thought", #selector(keepThought)))
        menu.addItem(item("Copy Thought Picture", #selector(copyThoughtPicture)))
        menu.addItem(item("Save a GIF of Rick…", #selector(saveGIF)))
        menu.addItem(item("Say Something", #selector(saySomething)))
        menu.addItem(item("Take a Breath", #selector(takeABreath), on: isBreathing))
        menu.addItem(.separator())
        menu.addItem(
            item("Follow Claude Code", #selector(toggleFollowClaude), on: hooksWired))
        menu.addItem(item("Follow Codex", #selector(toggleFollowCodex), on: codexHooksWired))
        // Homebrew starts him with `brew services`; a second LaunchAgent would
        // start a second copy (the instance lock would turn it away, noisily).
        if !isHomebrew {
            menu.addItem(item("Start at Login", #selector(toggleLoginItem), on: LoginItem.isEnabled))
        }

        let versionLabel = NSMenuItem(
            title: isManagedInstall
                ? "Version \(localVersion)\(Updater.branch == "beta" ? " (beta)" : "")"
                : "Version \(localVersion) (\(isHomebrew ? "Homebrew" : Bundle.main.bundleURL.pathExtension == "app" ? "standalone" : "dev build"))",
            action: nil, keyEquivalent: "")
        versionLabel.isEnabled = false
        menu.addItem(versionLabel)
        menu.addItem(item("Check for Updates", #selector(checkNow)))
        menu.addItem(item("Report a Problem", #selector(reportProblem)))
        if isManagedInstall {
            menu.addItem(item("Auto-Update", #selector(toggleAutoUpdate), on: autoUpdateEnabled))
            menu.addItem(item("Beta Updates", #selector(toggleBeta), on: Updater.branch == "beta"))
        }
        menu.addItem(.separator())
        menu.addItem(item("Quit Rick", #selector(quit)))
        return menu
    }

    /// Opens a GitHub issue pre-filled with the diagnostics a report needs —
    /// the reporter shouldn't have to know what a version string is or where
    /// the log lives.
    @objc private func reportProblem() {
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let body = """
            **What happened:**

            **What I expected:**

            ---
            Rick \(localVersion) · macOS \(os)
            If he crashed or vanished, attach `~/Library/Logs/rubin-buddy.log` — \
            it has no personal contents, only his own errors.
            """
        var parts = URLComponents(string: "https://github.com/\(Updater.repo)/issues/new")!
        parts.queryItems = [URLQueryItem(name: "body", value: body)]
        if let url = parts.url { NSWorkspace.shared.open(url) }
    }

    @objc private func checkNow() {
        say("Checking...")
        checkForUpdates(userAsked: true)
    }

    @objc private func toggleAutoUpdate() {
        preferences.set(!autoUpdateEnabled, forKey: Self.autoUpdateKey)
    }

    @objc private func toggleVisible() {
        if window.isVisible {
            bubble.hide()
            window.orderOut(nil)
        } else {
            window.orderFrontRegardless()
        }
    }

    private func bringBack(persist: Bool) {
        bubble.hide()
        perchedOn = nil  // standing on windows, he finds his window again from here
        window.setFrameOrigin(defaultOrigin(size: spriteSize()))
        if persist { saveOrigin() }
    }

    @objc private func bringBackAndShow() {
        bringBack(persist: true)  // the menu click is intentional; remember it
        window.orderFrontRegardless()
        request(isFocusing ? "meditate" : "glasses")
    }

    @objc private func setSize(_ sender: NSMenuItem) {
        guard Self.sizeChoices.indices.contains(sender.tag) else { return }
        applyScale(Self.sizeChoices[sender.tag].1)
    }

    /// One click before a call; restores itself. The failure mode of Silent
    /// was forgetting to turn him back on — this can't be forgotten.
    @objc private func toggleQuietHour() {
        quietUntil = inQuietHour ? .distantPast : Date().addingTimeInterval(60 * 60)
        preferences.set(quietUntil.timeIntervalSince1970, forKey: Self.quietKey)
        bubble.hide()
    }

    @objc private func setChatter(_ sender: NSMenuItem) {
        guard Self.chatterChoices.indices.contains(sender.tag) else { return }
        let choice = Self.chatterChoices[sender.tag]
        Buddy.quietSecondsRange = choice.1
        preferences.set(choice.0, forKey: Self.chatterKey)
        scheduleNextLine()
    }

    @objc private func selectAnimation(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        finishFocus(announce: false)
        cancelFidget()
        request(name)
    }

    @objc private func copyLastSaid() {
        guard !lastSaid.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lastSaid, forType: .string)
    }

    @objc private func saySomething() {
        window.orderFrontRegardless()
        speakLine()
        scheduleNextLine()
    }

    // MARK: Claude Code hooks

    private var claudeSettingsURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/settings.json")
    }

    /// The hooks script tags every entry it writes with "rubin-buddy", which is
    /// also how it recognises its own entries to remove — so presence of the
    /// marker is exactly "wired".
    private var hooksWired: Bool {
        (try? String(contentsOf: claudeSettingsURL, encoding: .utf8))?
            .contains("rubin-buddy") ?? false
    }

    /// One click instead of a trip to the terminal. Shells out to the same
    /// hooks.sh the terminal path uses, so there is exactly one implementation
    /// of the settings merge.
    @objc private func toggleFollowClaude() {
        let script = appDirectory.appendingPathComponent("hooks.sh").path
        guard FileManager.default.fileExists(atPath: script) else {
            say("Can't find hooks.sh. Reinstall me.")
            return
        }
        let wasWired = hooksWired
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = wasWired ? [script, "--remove"] : [script]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
            task.waitUntilExit()
        } catch {
            say("Couldn't run it. Try ~/.rubin-buddy/hooks.sh")
            return
        }
        // Believe the file, not the exit code.
        switch (wasWired, hooksWired) {
        case (false, true): say("Following. Open a fresh session.")
        case (true, false): say("Not following.")
        default: say("That didn't take. Try ~/.rubin-buddy/hooks.sh")
        }
    }

    private var codexSettingsURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/hooks.json")
    }
    private var codexHooksWired: Bool {
        (try? String(contentsOf: codexSettingsURL, encoding: .utf8))?.contains("# rubin-buddy") ?? false
    }
    @objc private func toggleFollowCodex() {
        let script = appDirectory.appendingPathComponent("hooks.sh").path
        guard FileManager.default.fileExists(atPath: script) else { say("Reinstall me to connect Codex."); return }
        let wasWired = codexHooksWired
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = wasWired ? [script, "--codex", "--remove"] : [script, "--codex"]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do { try task.run(); task.waitUntilExit() }
        catch { say("Couldn’t connect. Try ~/.rubin-buddy/hooks.sh --codex"); return }
        if task.terminationStatus != 0 { say("Couldn’t update Codex hooks. Your settings were kept."); return }
        if wasWired { say("No longer following Codex.") }
        else {
            say("Almost there. Open /hooks in Codex and trust Rick’s hooks, then start a new session.")
            let alert = NSAlert()
            alert.messageText = "One more step in Codex"
            alert.informativeText = "Rick’s hooks are configured. In Codex, open /hooks to review and trust them, then open a new session. Rick only keeps session status and the project folder name; he does not save prompts or transcripts."
            alert.addButton(withTitle: "Got it")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc private func toggleLoginItem() {
        LoginItem.setEnabled(
            !LoginItem.isEnabled,
            executable: Bundle.main.executableURL?.path ?? appDirectory.appendingPathComponent("buddy").path,
            logPath: FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Logs/rubin-buddy.log").path)
    }

    @objc private func quit() {
        if !perchEnabled { saveOrigin() }  // a window's edge isn't his spot
        NSApp.terminate(nil)
    }
}
