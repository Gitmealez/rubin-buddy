// What the app and its widgets share: the Another count, so both show the
// same line, and your day (Life, in RickLife.swift) — the one thing, what's
// waiting to go in the room, a studio hour.
//
// A free Apple ID can't give them a shared App Group (Xcode turns the
// capability on but attaches no group to the profile), but its profiles allow
// any keychain group under the team, so each lives in one keychain item in a
// group both targets list. A build signed without a team (the Simulator's
// unsigned build) has no group, and each side keeps its own copy instead.
//
// A read that fails is never followed by a write: a widget refreshing while
// the phone is locked must not overwrite the day with an empty one.

import Foundation
import Security

enum SharedKeychain {
    enum Read {
        case found(Data)
        case missing
        case failed
    }

    /// $(AppIdentifierPrefix)<bundle prefix>.rick.shared, from Info.plist.
    /// Unsigned builds have no team prefix, and so no group.
    private static var group: String? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "RickKeychainGroup") as? String,
              !group.hasPrefix("."), !group.contains("$(") else { return nil }
        return group
    }

    private static func item(_ account: String, in group: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "rick",
         kSecAttrAccount as String: account,
         kSecAttrAccessGroup as String: group]
    }

    private static func localKey(_ account: String) -> String { "shared.\(account)" }

    static func read(_ account: String) -> Read {
        guard let group else {
            return UserDefaults.standard.data(forKey: localKey(account)).map(Read.found) ?? .missing
        }
        var query = item(account, in: group)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: AnyObject?
        switch SecItemCopyMatching(query as CFDictionary, &found) {
        case errSecSuccess:
            guard let data = found as? Data else { return .failed }
            return .found(data)
        case errSecItemNotFound:
            return .missing
        default:
            return .failed  // locked before the first unlock, or the keychain is busy
        }
    }

    @discardableResult
    static func write(_ account: String, _ data: Data) -> Bool {
        guard let group else {
            UserDefaults.standard.set(data, forKey: localKey(account))
            return true
        }
        let query = item(account, in: group)
        let update: [String: Any] = [
            kSecValueData as String: data,
            // Widgets refresh while the phone is locked.
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            return SecItemAdd(query.merging(update) { $1 } as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }
}

/// The Another count. A failed read shows the last count this side saw.
enum SharedSkip {
    private static let seenKey = "sharedSkip"

    static var value: Int {
        switch SharedKeychain.read("another") {
        case .found(let data):
            if let count = Int(String(decoding: data, as: UTF8.self)) {
                UserDefaults.standard.set(count, forKey: seenKey)
                return count
            }
            return UserDefaults.standard.integer(forKey: seenKey)
        case .missing:
            return 0
        case .failed:
            return UserDefaults.standard.integer(forKey: seenKey)
        }
    }

    /// One more Another: the new count. If the shared count can't be read,
    /// this side moves on alone rather than overwrite it.
    static func advance() -> Int {
        switch SharedKeychain.read("another") {
        case .failed:
            let next = UserDefaults.standard.integer(forKey: seenKey) + 1
            UserDefaults.standard.set(next, forKey: seenKey)
            return next
        default:
            let next = value + 1
            UserDefaults.standard.set(next, forKey: seenKey)
            SharedKeychain.write("another", Data(String(next).utf8))
            return next
        }
    }
}

/// Your day, as the app and the widgets share it.
enum SharedLife {
    private static let seenKey = "sharedLifeSeen"

    /// The shared copy; nil when it couldn't be read (so nothing may be written).
    static func load() -> Life? {
        switch SharedKeychain.read("life") {
        case .found(let data):
            guard let life = try? JSONDecoder().decode(Life.self, from: data) else { return nil }
            UserDefaults.standard.set(data, forKey: seenKey)
            return life
        case .missing:
            return Life()
        case .failed:
            return nil
        }
    }

    /// For showing: the shared copy, or the last one this side saw.
    static var current: Life {
        if let life = load() { return life }
        return UserDefaults.standard.data(forKey: seenKey)
            .flatMap { try? JSONDecoder().decode(Life.self, from: $0) } ?? Life()
    }

    /// Read, change, write — only if the read worked and something changed.
    /// Returns the day as it now stands, or nil if it couldn't be changed.
    @discardableResult
    static func update(_ change: (inout Life) -> Bool) -> Life? {
        guard var life = load() else { return nil }
        guard change(&life) else { return life }
        guard let data = try? JSONEncoder().encode(life), SharedKeychain.write("life", data) else { return nil }
        UserDefaults.standard.set(data, forKey: seenKey)
        return life
    }
}
