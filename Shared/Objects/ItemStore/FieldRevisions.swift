//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Foundation

/// Tracks field revisions so older partial responses cannot overwrite newer values
struct FieldRevisions: Sendable {

    private var fields: [String: UInt64] = [:]
    /// A replacement blocks older responses even for fields it omitted
    private var replacement: UInt64 = 0

    var latest: UInt64 {
        max(replacement, fields.values.max() ?? 0)
    }

    func accepts(_ revision: UInt64) -> Bool {
        revision >= replacement
    }

    mutating func clear(at revision: UInt64) {
        fields.removeAll()
        replacement = revision
    }

    mutating func fieldsToMerge(
        present: Set<String>,
        allFields: Set<String>,
        revision: UInt64,
        replacing: Bool
    ) -> Set<String> {
        guard accepts(revision) else { return [] }

        let candidates = replacing ? allFields.union(present) : present
        let accepted = candidates.filter { revision >= fields[$0, default: 0] }
        for field in accepted {
            fields[field] = revision
        }
        if replacing {
            replacement = revision
        }
        return accepted
    }
}
