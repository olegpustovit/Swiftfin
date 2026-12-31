//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Foundation
import JellyfinAPI

struct SidebarPreferences: Codable {

    var order: [String] = []
    var hidden: Set<String> = []

    init(data: Data) {
        self = (try? JSONDecoder().decode(Self.self, from: data)) ?? .init()
    }

    init() {}

    var data: Data {
        (try? JSONEncoder().encode(self)) ?? Data()
    }

    func applying(to libraries: [BaseItemDto], includingHidden: Bool = false) -> [BaseItemDto] {
        let positions = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        return libraries.enumerated()
            .filter { includingHidden || !hidden.contains($0.element.id ?? "") }
            .sorted {
                let left = positions[$0.element.id ?? ""] ?? (order.count + $0.offset)
                let right = positions[$1.element.id ?? ""] ?? (order.count + $1.offset)
                return left < right
            }
            .map(\.element)
    }
}
