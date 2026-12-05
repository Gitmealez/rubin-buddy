import AppKit
import CoreAudio
import Darwin
import ImageIO
import UniformTypeIdentifiers

// MARK: - Updates

/// Checks the repo's VERSION file and reinstalls when it's newer.
///
/// Pinned to one repo and one file over HTTPS. The heavy lifting is in
/// install.sh, which builds from source and only replaces the running copy once
/// the build succeeds — so a broken commit upstream can't leave you with a
/// buddy that won't start.
enum Updater {
    static let repo = "Gitmealez/rubin-buddy"
    /// "beta" when you opted in from the menu (or installed with
    /// RUBIN_BRANCH=beta); install.sh reads the same file, so the check and the
    /// install always agree on where updates come from.
    static var channelFile: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".rubin-buddy/channel")
    }
    static var branch: String {
        let word = (try? String(contentsOf: channelFile, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return word == "beta" ? "beta" : "main"
    }

    /// The contents API, not raw.githubusercontent.com. Raw serves a cached copy
    /// for about five minutes — irrelevant for the periodic check, but it makes a
    /// manual "Check for Updates" report the old version right after a release.
    /// The API is uncached; 60 requests/hour unauthenticated is far more than a
    /// six-hourly poll needs.
    static var versionURL: URL {
        URL(string: "https://api.github.com/repos/\(repo)/contents/VERSION?ref=\(branch)")!
    }
    /// Falls back here if the API is unreachable or rate-limited.
    static var versionFallbackURL: URL {
        URL(string: "https://raw.githubusercontent.com/\(repo)/\(branch)/VERSION")!
    }
    static var installerURL: URL {
        URL(string: "https://rick-buddy.netlify.app/install.sh")!
    }

    /// Numeric compare, so 1.10.0 correctly beats 1.9.0 — a plain string
    /// comparison gets that backwards.
    static func isNewer(_ remote: String, than local: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            s.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
        }
        let (r, l) = (parts(remote), parts(local))
        for i in 0..<max(r.count, l.count) {
            let a = i < r.count ? r[i] : 0
            let b = i < l.count ? l[i] : 0
            if a != b { return a > b }
        }
        return false
    }

    private static func fetch(_ url: URL, api: Bool, _ done: @escaping (String?) -> Void) {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 15
        if api {
            // Hands back the file's bytes instead of JSON with base64 in it.
            request.setValue("application/vnd.github.raw", forHTTPHeaderField: "Accept")
        }
        URLSession.shared.dataTask(with: request) { data, response, _ in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200,
                let text = data.flatMap({ String(data: $0, encoding: .utf8) })?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                !text.isEmpty, text.first?.isNumber == true
            else {
                done(nil)
                return
            }
            done(text)
        }.resume()
    }

    static func fetchLatest(_ done: @escaping (String?) -> Void) {
        fetch(versionURL, api: true) { viaAPI in
            if let viaAPI {
                DispatchQueue.main.async { done(viaAPI) }
                return
            }
            fetch(versionFallbackURL, api: false) { viaRaw in
                DispatchQueue.main.async { done(viaRaw) }
            }
        }
    }

    /// Runs the installer detached. It stops the old copy and starts the new
    /// one itself, so this process is expected to die partway through — which
    /// is why it must not be a child that dies with us.
    /// Runs the installer detached. Success normally kills this very process
    /// (the installer replaces and restarts us), so the termination handler
    /// firing with a bad status — or at all, in a process still alive — means
    /// the update failed and someone should hear about it.
    ///
    /// Downloaded to a file first, never `curl | sh`: piping executes the
    /// script as it streams, and a dropped connection mid-transfer would run a
    /// truncated prefix of it. RUBIN_AUTO=1 tells the installer it's running
    /// headless so it must never prompt.
    static var installerTask: Process?

    static func runInstaller(onFailure: @escaping (String) -> Void) {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("rubin-buddy-install-\(getpid()).sh")
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = [
            "-c",
            "curl -fsSL '\(installerURL.absoluteString)' -o '\(tmp.path)' "
                + "&& RUBIN_AUTO=1 sh '\(tmp.path)'; s=$?; rm -f '\(tmp.path)'; exit $s",
        ]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        task.standardInput = FileHandle.nullDevice
        task.terminationHandler = { finished in
            installerTask = nil
            if finished.terminationStatus != 0 {
                DispatchQueue.main.async {
                    onFailure("Update failed. Run ~/.rubin-buddy/update.sh in Terminal.")
                }
            }
        }
        do {
            try task.run()
            installerTask = task
        } catch {
            onFailure("Couldn't start the update.")
        }
    }
}
