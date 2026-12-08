// The "Another" count, shared by the app and its widgets so both show the
// same line: tap Another in either and the other follows.
//
// A free Apple ID can't give them a shared App Group (Xcode turns the
// capability on but attaches no group to the profile), but its profiles allow
// any keychain group under the team, so the count lives in one keychain item
// in a group both targets list. If the keychain can't be reached (a Simulator
// build signed without a team, or a widget refresh before the phone's first
// unlock), each side falls back to the last count it saw.

import Foundation
import Security

enum SharedSkip {
    private static let fallbackKey = "sharedSkip"

    /// $(AppIdentifierPrefix)<bundle prefix>.rick.shared, from Info.plist.
    /// Unsigned builds have no team prefix, and so no group.
    private static var group: String? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "RickKeychainGroup") as? String,
              !group.hasPrefix("."), !group.contains("$(") else { return nil }
        return group
    }

    private static var item: [String: Any]? {
        group.map {
            [kSecClass as String: kSecClassGenericPassword,
             kSecAttrService as String: "rick",
             kSecAttrAccount as String: "another",
             kSecAttrAccessGroup as String: $0]
        }
    }

    static var value: Int {
        get {
            if var query = item {
                query[kSecReturnData as String] = true
                query[kSecMatchLimit as String] = kSecMatchLimitOne
                var found: AnyObject?
                let status = SecItemCopyMatching(query as CFDictionary, &found)
                if status == errSecItemNotFound { return 0 }
                if status == errSecSuccess, let data = found as? Data,
                   let count = Int(String(decoding: data, as: UTF8.self)) {
                    UserDefaults.standard.set(count, forKey: fallbackKey)
                    return count
                }
            }
            return UserDefaults.standard.integer(forKey: fallbackKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: fallbackKey)
            guard let query = item else { return }
            let update: [String: Any] = [
                kSecValueData as String: Data(String(newValue).utf8),
                // Widgets refresh while the phone is locked.
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
            ]
            if SecItemUpdate(query as CFDictionary, update as CFDictionary) == errSecItemNotFound {
                SecItemAdd(query.merging(update) { $1 } as CFDictionary, nil)
            }
        }
    }

    /// One more Another: the new count.
    static func advance() -> Int {
        let next = value + 1
        value = next
        return next
    }
}
