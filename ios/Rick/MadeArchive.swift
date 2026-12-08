// Everything you've made or done, kept by the app on the phone: the room's
// contents and the list under it. The widgets only add to a small inbox in the
// shared keychain (Shared/SharedStore.swift); the app files it here whenever
// it opens, so the shared copy never grows.

import Foundation

enum MadeArchive {
    private static var url: URL? {
        guard let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("made.json")
    }

    static func load() -> [Made] {
        guard let url, let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Made].self, from: data)) ?? []
    }

    static func save(_ made: [Made]) {
        guard let url, let data = try? JSONEncoder().encode(made) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
