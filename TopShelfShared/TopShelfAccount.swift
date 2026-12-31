//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Foundation
import Security

/// Only this Keychain record contains the token shared with the extension.
/// The App Group holds a profile pointer, cached item metadata and artwork.
struct TopShelfAccount: Codable, Equatable, Sendable {

    let serverURL: URL
    let serverID: String
    let userID: String
    let token: String
    let hiddenIDs: Set<String>

    private static var group: String {
        Bundle.main.object(forInfoDictionaryKey: "SwiftfinAppGroup") as? String ?? "group.com.microapps.swiftfinx"
    }

    private static var preferences: UserDefaults? {
        UserDefaults(suiteName: group)
    }

    static var cacheDirectory: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("TopShelf", isDirectory: true)
    }

    private static func query(profile: String) throws -> [String: Any] {
        guard let accessGroup = Bundle.main.object(forInfoDictionaryKey: "SwiftfinSharedKeychainGroup") as? String,
              !accessGroup.contains("$(") else { throw KeychainError(status: errSecMissingEntitlement) }

        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "SwiftfinX.TopShelf",
            kSecAttrAccount as String: profile,
            kSecAttrAccessGroup as String: accessGroup,
            kSecUseUserIndependentKeychain as String: true,
        ]
    }

    func save() throws {
        let profile = Self.preferences?.string(forKey: "topShelf.profile") ?? UUID().uuidString
        let query = try Self.query(profile: profile)
        let data = try JSONEncoder().encode(self)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw KeychainError(status: added) }
        } else if status != errSecSuccess {
            throw KeychainError(status: status)
        }
        Self.preferences?.set(profile, forKey: "topShelf.profile")
    }

    static func load() throws -> TopShelfAccount? {
        guard let profile = preferences?.string(forKey: "topShelf.profile") else { return nil }

        var query = try query(profile: profile)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let data = result as? Data else { throw KeychainError(status: status) }

        return try JSONDecoder().decode(Self.self, from: data)
    }

    static func clear() {
        if let profile = preferences?.string(forKey: "topShelf.profile"), let query = try? query(profile: profile) {
            SecItemDelete(query as CFDictionary)
        }
        preferences?.removeObject(forKey: "topShelf.profile")
        // Removing the pointer makes any old cache inaccessible on sign-out.
    }

    func link(kind: String, itemID: String) -> URL? {
        var components = URLComponents()
        components.scheme = "swiftfinx"
        components.host = kind
        components.path = "/\(itemID)"
        components.queryItems = [URLQueryItem(name: "server", value: serverID), URLQueryItem(name: "user", value: userID)]
        return components.url
    }

    func apiURL(path: String, query: [URLQueryItem] = []) -> URL? {
        let url = path.split(separator: "/").reduce(serverURL) { $0.appendingPathComponent(String($1)) }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.queryItems = query.isEmpty ? nil : query
        return components?.url
    }

    struct KeychainError: LocalizedError {

        let status: OSStatus
        var errorDescription: String? {
            "Top Shelf credentials could not be accessed (\(status))."
        }
    }
}
