//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import JellyfinAPI

/// Resume rows are already ordered by recency. Next Up is ordered by the server's
/// last watch activity for each show. Prefer a resumable episode when both feeds contain a series.
enum ContinueWatchingSelection {

    static func merge<Row>(resumed: [Row], upcoming: [Row], item: (Row) -> BaseItemDto) -> [Row] {
        var seenItems: Set<String> = []
        var seenSeries: Set<String> = []

        // Jellyfin can suggest unwatched premieres in Next Up. A premiere with
        // playback progress already arrives in the resume feed.
        let nextEpisodes = upcoming.filter { row in
            let dto = item(row)
            return dto.type == .episode && !(dto.parentIndexNumber == 1 && dto.indexNumber == 1)
        }

        return (resumed + nextEpisodes).filter { row in
            let dto = item(row)
            guard let id = dto.id, !id.isEmpty, dto.locationType != .virtual, seenItems.insert(id).inserted else { return false }
            guard dto.type == .episode, let series = dto.seriesID, !series.isEmpty else { return true }

            return seenSeries.insert(series).inserted
        }
    }
}
