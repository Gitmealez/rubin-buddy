import AppKit
import CoreAudio
import Darwin
import ImageIO
import UniformTypeIdentifiers

// MARK: - Login item

/// The launchd agent that starts him at login. Toggled from the menu bar.
enum LoginItem {
    static let label = "co.desklify.rubinbuddy"

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    private static func launchctl(_ args: [String]) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        task.arguments = args
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try? task.run()
        task.waitUntilExit()
    }

    static func setEnabled(_ on: Bool, executable: String, logPath: String) {
        let domain = "gui/\(getuid())"
        guard on else {
            // Deliberately no `bootout`: disabling "start at login" shouldn't
            // also kill the copy that's running right now. Removing the plist
            // is enough to stop it loading next login.
            try? FileManager.default.removeItem(at: plistURL)
            launchctl(["disable", "\(domain)/\(label)"])
            return
        }

        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [executable],
            "RunAtLoad": true,
            // Restart him after a crash; menu Quit exits 0 and stays quit.
            "KeepAlive": ["SuccessfulExit": false],
            "ProcessType": "Interactive",
            "StandardErrorPath": logPath,
        ]
        try? FileManager.default.createDirectory(
            at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? PropertyListSerialization.data(
            fromPropertyList: plist, format: .xml, options: 0)
        {
            try? data.write(to: plistURL)
        }
        launchctl(["enable", "\(domain)/\(label)"])
        // Fails harmlessly if the job is already bootstrapped this session.
        launchctl(["bootstrap", domain, plistURL.path])
    }
}
