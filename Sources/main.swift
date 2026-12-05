import AppKit
import CoreAudio
import Darwin
import ImageIO
import UniformTypeIdentifiers

// MARK: - Entry point

let args = Array(CommandLine.arguments.dropFirst())
let env = ProcessInfo.processInfo.environment
let home = FileManager.default.homeDirectoryForCurrentUser
let here = appDirectory

let version =
    (try? String(contentsOf: here.appendingPathComponent("VERSION"), encoding: .utf8))?
    .trimmingCharacters(in: .whitespacesAndNewlines) ?? "0.0.0"

if args.contains("--version") || args.contains("-v") {
    print("rubin-buddy \(version)")
    exit(0)
}
if args.contains("--help") || args.contains("-h") {
    print(
        """
        rubin-buddy \(version) — an 8-bit desktop buddy.

          buddy [framesDir] [scale]

          --version   print the version
          --help      this

        Environment: RUBIN_SCALE, RUBIN_CHATTER (e.g. 150-420), RUBIN_LINES,
        RUBIN_STATE, RUBIN_FRAMES, RUBIN_DEBUG=1, RUBIN_UPDATE_DELAY.

        Settings live in the menu bar. https://github.com/Gitmealez/rubin-buddy
        """)
    exit(0)
}

// Flags are handled above; anything left that starts with '-' isn't a path, and
// treating it as one produced a baffling "manifest.json not found" error.
let positional = args.filter { !$0.hasPrefix("-") }

let framesDir: URL = {
    if let arg = positional.first { return URL(fileURLWithPath: arg) }
    if let fromEnv = env["RUBIN_FRAMES"] { return URL(fileURLWithPath: fromEnv) }
    return here.appendingPathComponent("frames")
}()

// 2.5 lands on exactly 5 device pixels per sprite pixel on a 2x display.
Buddy.scaleFromLaunch = positional.count > 1 || env["RUBIN_SCALE"] != nil
let scale = max(
    1.0, Double(positional.count > 1 ? positional[1] : env["RUBIN_SCALE"] ?? "") ?? 2.5)

let stateFile: URL = {
    if let fromEnv = env["RUBIN_STATE"] { return URL(fileURLWithPath: fromEnv) }
    return home.appendingPathComponent(".rubin-buddy/state")
}()

let linesFile: URL = {
    if let fromEnv = env["RUBIN_LINES"] { return URL(fileURLWithPath: fromEnv) }
    return here.appendingPathComponent("lines.txt")
}()

Buddy.debug = env["RUBIN_DEBUG"] == "1"

// Testing only: contextual triggers are minutes-to-hours apart by design, which
// makes them unverifiable in a sitting. This compresses them to seconds.
if env["RUBIN_CTX_FAST"] == "1" {
    Buddy.ctxCooldown = 12
    Buddy.ctxWait = 8
    Buddy.ctxStretch = 40
    Buddy.ctxGap = 20
    Buddy.fidgetEvery = 5...9
    Buddy.fidgetLength = 3...5
    Buddy.fidgetAfterRest = 2...4
    Buddy.breakEvery = 30
    Buddy.breakReset = 10
    Buddy.meditateAfter = 15
    Buddy.sleepAfter = 25
    Buddy.busyStaleAfter = 60
    Buddy.arrivalGap = 40
    Buddy.returnGap = 90
    Buddy.weekEndWeekday = Calendar.current.component(.weekday, from: Date())
    Buddy.weekEndHour = 0
    Buddy.longTaskAfter = 18
}
// Testing only: pretend it's the middle of the night.
if env["RUBIN_FORCE_NIGHT"] == "1" {
    Buddy.nightWindow = (start: 0, end: 24)
}

if let spec = env["RUBIN_CHATTER"] {
    let parts = spec.split(separator: "-").compactMap { Int($0) }
    if parts.count == 2, parts[0] > 0, parts[1] >= parts[0] {
        Buddy.quietSecondsRange = parts[0]...parts[1]
        Buddy.chatterFromLaunch = true
    }
}

guard acquireInstanceLock(at: stateFile.deletingLastPathComponent()) else {
    FileHandle.standardError.write("buddy: already running\n".data(using: .utf8)!)
    exit(0)
}

let sprites: SpriteSet
do {
    sprites = try SpriteSet(framesDir: framesDir)
} catch {
    FileHandle.standardError.write(
        "buddy: could not load frames from \(framesDir.path): \(error.localizedDescription)\n"
            .data(using: .utf8)!)
    exit(1)
}

// Development and CI: draw him and his panels to PNG files, then leave.
if let directory = env["RUBIN_RENDER"] {
    _ = NSApplication.shared
    Render.run(to: URL(fileURLWithPath: directory), sprites: sprites)
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)  // menu bar only, no Dock icon
let buddy = Buddy(sprites: sprites, scale: scale, stateFile: stateFile, linesFile: linesFile)
app.run()
