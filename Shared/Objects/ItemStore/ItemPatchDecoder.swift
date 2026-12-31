//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Foundation

/// Raw JSON is inspected away from the UI actor. Only typed DTOs and immutable
/// field-presence sets cross back into ItemStore.
actor ItemPatchDecoder {

    static let shared = ItemPatchDecoder()

    func patches(
        from provider: some BaseItemPatchProvider,
        data: Data,
        scope: ItemPatch.Scope = .partial
    ) throws -> [ItemPatch] {
        let object = try JSONSerialization.jsonObject(with: data)
        return try Array(provider.patches(from: object, scope: scope))
    }

    func userDataFields(from data: Data) throws -> Set<String> {
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        return Set(object.keys)
    }
}
