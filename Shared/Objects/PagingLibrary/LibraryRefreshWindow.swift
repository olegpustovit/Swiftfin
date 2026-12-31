//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

/// Server offsets and visible counts can differ after filtering or duplicate
/// records. A refresh must cover both extents before replacing the collection.
struct LibraryRefreshWindow {

    let offset: Int
    let visibleCount: Int

    func needsAnotherPage(nextOffset: Int, visibleCount: Int, hasMore: Bool) -> Bool {
        hasMore && (nextOffset < offset || visibleCount < self.visibleCount)
    }
}
