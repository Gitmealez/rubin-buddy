import AppKit
import CoreAudio
import Darwin
import ImageIO
import UniformTypeIdentifiers

// MARK: - Windows to stand on

/// The window he stands on: the frontmost app's frontmost ordinary window, in
/// AppKit coordinates. Read from the window list, which gives bounds and owners
/// without any permission — titles would need Screen Recording, and he never
/// asks for them.
enum PerchTarget {
    /// He's in front and there's no app before him to go by: stay put.
    case keep
    /// Nothing to stand on — the desktop, or an app with no windows open.
    case none
    case window(id: CGWindowID, frame: NSRect, app: String)

    /// The last app other than him to come to the front. Clicking or dragging
    /// him makes him the front app; he goes by where you were before that.
    static var lastOtherApp: NSRunningApplication?

    static func current() -> PerchTarget {
        guard var app = NSWorkspace.shared.frontmostApplication else { return .none }
        if app.processIdentifier == getpid() {
            guard let before = lastOtherApp, !before.isTerminated else { return .keep }
            app = before
        }
        let pid = app.processIdentifier
        guard
            let list = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]]
        else { return .none }
        // The window list's origin is the top-left of the menu bar display.
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        for info in list {
            guard (info[kCGWindowOwnerPID as String] as? Int).map({ pid_t($0) }) == pid,
                (info[kCGWindowLayer as String] as? Int) == 0,
                (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.1,
                let number = info[kCGWindowNumber as String] as? Int,
                let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                let rect = CGRect(dictionaryRepresentation: bounds),
                rect.width >= 200, rect.height >= 120  // not a palette or a popover
            else { continue }
            return .window(
                id: CGWindowID(number),
                frame: NSRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height),
                app: app.bundleIdentifier ?? "pid \(pid)")
        }
        return .none
    }
}
