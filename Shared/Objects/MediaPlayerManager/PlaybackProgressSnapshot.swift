//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Foundation
import JellyfinAPI

/// The immediate local result of stopping playback, before the stop report's
/// round trip. The server is still authoritative for its completion thresholds.
enum PlaybackProgressSnapshot {

    static func userData(
        item: BaseItemDto,
        positionTicks: Int,
        durationTicks: Int?,
        reachedCredits: Bool
    ) -> UserItemDataDto {
        let position = max(0, durationTicks.map { min(positionTicks, max(0, $0)) } ?? positionTicks)
        let completed = reachedCredits || durationTicks.map { $0 > 0 && position >= $0 } == true
        var data = item.userData ?? UserItemDataDto(key: item.id ?? "")
        data.itemID = item.id
        data.playbackPositionTicks = completed ? 0 : position
        data.isPlayed = completed || data.isPlayed == true
        if let durationTicks, durationTicks > 0 {
            data.playedPercentage = completed ? 100 : min(100, Double(position) / Double(durationTicks) * 100)
        }
        data.lastPlayedDate = .now
        return data
    }
}
