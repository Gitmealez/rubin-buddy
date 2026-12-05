// Rick: an 8-bit, Rick-Rubin-inspired desktop buddy.
//
// A borderless, transparent, always-on-top window that sits on the desktop,
// reacts to what Claude Code is doing, and occasionally says something. Lives in
// the menu bar; no Dock icon.
//
// Build:  swiftc -O Sources/*.swift -o buddy
// Run:    ./buddy [framesDir] [scale]
//
// This file holds what every other file leans on: where he lives, his
// preferences, the two colours he is drawn in, the single-instance lock, and
// pixel snapping.

import AppKit
import CoreAudio
import Darwin
import ImageIO
import UniformTypeIdentifiers

// A separate suite lets integration checks run without touching a user's Rick.
let appDirectory = Bundle.main.bundleURL.pathExtension == "app"
    ? (Bundle.main.resourceURL ?? Bundle.main.bundleURL) : Bundle.main.bundleURL

let preferences: UserDefaults = ProcessInfo.processInfo.environment["RUBIN_PREFS_SUITE"]
    .flatMap { UserDefaults(suiteName: $0) } ?? .standard


let PAPER = NSColor(srgbRed: 0.965, green: 0.953, blue: 0.925, alpha: 1)  // beard white
let INK = NSColor(srgbRed: 0.090, green: 0.071, blue: 0.059, alpha: 1)  // outline

// MARK: - Single instance

/// Held for the process lifetime; the flock releases when we exit, however we go.
var instanceLockDescriptor: Int32 = -1

/// Two of him on screen is confusing, and both copies would fight over the same
/// state file and saved position. Cheaper to refuse than to coordinate: an
/// advisory flock that the kernel drops for us on exit, so a crash can't leave a
/// stale lock behind the way a pidfile would.
func acquireInstanceLock(at directory: URL) -> Bool {
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let path = directory.appendingPathComponent(".lock").path
    let fd = open(path, O_CREAT | O_RDWR, 0o644)
    guard fd >= 0 else { return true }  // can't lock: better to run than not to
    if flock(fd, LOCK_EX | LOCK_NB) != 0 {
        close(fd)
        return false
    }
    instanceLockDescriptor = fd
    return true
}

// MARK: - Geometry

/// One sprite pixel, in points, such that it covers a whole number of *device*
/// pixels. At fractional scales an unsnapped size makes some sprite pixels 4
/// device pixels wide and others 5, which reads as a wobble on straight edges.
func snappedPixelSize(scale: Double, screen: NSScreen?) -> Double {
    let backing = Double(screen?.backingScaleFactor ?? 2.0)
    let devicePixels = max(1.0, (scale * backing).rounded())
    return devicePixels / backing
}
