//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Foundation

struct DeepLink: Equatable {

    enum Destination: Equatable {

        case item(id: String)
        case play(id: String)
        case library(id: String)
    }

    let serverID: String
    let userID: String
    let destination: Destination

    init?(_ url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              ["swiftfinx", "swiftfin", "jellyfin"].contains(scheme),
              components.fragment == nil,
              components.port == nil,
              components.user == nil,
              components.password == nil,
              let host = components.host else { return nil }

        let path = components.path.split(separator: "/").map(String.init)
        let kind: String
        let itemID: String

        if ["item", "play", "library"].contains(host) {
            guard path.count == 1 else { return nil }

            let server = components.queryItems?.filter { $0.name == "server" } ?? []
            let user = components.queryItems?.filter { $0.name == "user" } ?? []
            guard server.count == 1,
                  user.count == 1,
                  let serverID = server.first?.value,
                  let userID = user.first?.value,
                  Self.validID(serverID),
                  Self.validID(userID) else { return nil }

            self.serverID = serverID
            self.userID = userID
            kind = host
            itemID = path[0]
        } else {
            guard path.count == 3,
                  components.query == nil,
                  Self.validID(host),
                  Self.validID(path[0]) else { return nil }

            self.serverID = host
            self.userID = path[0]
            kind = path[1]
            itemID = path[2]
        }

        guard Self.validID(itemID) else { return nil }

        switch kind {
        case "item": destination = .item(id: itemID)
        case "play": destination = .play(id: itemID)
        case "library": destination = .library(id: itemID)
        default: return nil
        }
    }

    private static func validID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy {
            (48 ... 57).contains($0) || (65 ... 90).contains($0) || (97 ... 122).contains($0) || $0 == 45 || $0 == 95
        }
    }
}

enum DeepLinkError: Error {

    case missingServer(String)
    case missingUser(String)
}
