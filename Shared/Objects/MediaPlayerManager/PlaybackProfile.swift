//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import JellyfinAPI

@MainActor
enum PlaybackProfile: Equatable {

    case local(MediaPlayerType)

    var supportsSecondarySubtitles: Bool {
        switch self {
        case .local(.mpv):
            true
        default:
            false
        }
    }

    var requiresHLS: Bool {
        switch self {
        case .local:
            false
        }
    }

    func deviceProfile(
        configuration: MediaPlaybackConfiguration,
        maxBitrate: Int,
        mediaSource: MediaSourceInfo
    ) -> DeviceProfile {
        switch self {
        case let .local(player):
            .build(for: player, configuration: configuration, maxBitrate: maxBitrate, mediaSource: mediaSource)
        }
    }
}
