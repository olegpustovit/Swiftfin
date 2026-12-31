//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Foundation
import JellyfinAPI

struct MediaTrackIndexMap: Equatable {

    private var playerIndexesByJellyfinIndex: [Int: Int]

    init(_ playerIndexesByJellyfinIndex: [Int: Int] = [:]) {
        self.playerIndexesByJellyfinIndex = playerIndexesByJellyfinIndex
    }

    func playerIndex(for jellyfinIndex: Int?) -> Int? {
        guard let jellyfinIndex, jellyfinIndex != -1 else { return -1 }

        return playerIndexesByJellyfinIndex[jellyfinIndex]
    }

    mutating func setPlayerIndex(_ playerIndex: Int, for jellyfinIndex: Int) {
        playerIndexesByJellyfinIndex[jellyfinIndex] = playerIndex
    }

    /// Only tracks actually carried by AVPlayer's asset may be matched to its selection groups.
    /// A transcoded asset carries the negotiated audio track; sidecars and burned captions
    /// are not selectable options in the asset.
    static func avPlayerStreams(
        from streams: [MediaStream],
        isTranscoding: Bool,
        selectedAudioStreamIndex: Int?
    ) -> [MediaStream] {
        streams.filter { stream in
            guard let index = stream.index, index >= 0 else { return false }

            switch stream.type {
            case .audio:
                return stream.isExternal != true && (!isTranscoding || index == selectedAudioStreamIndex)

            case .subtitle:
                switch stream.deliveryMethod {
                case .hls:
                    return true
                case .external, .encode, .drop:
                    return false
                case .embed, nil:
                    return stream.isExternal != true
                }

            default:
                return false
            }
        }
    }

    /// Maps Jellyfin stream indexes to positions in each player track array.
    /// Embedded tracks keep their order, while transcoding exposes only the selected audio track.
    /// Sidecar subtitles are resolved after loading.
    static func build(
        from mediaStreams: [MediaStream],
        for playMethod: PlayMethod,
        selectedAudioStreamIndex: Int
    ) -> MediaTrackIndexMap {
        var indexMap = MediaTrackIndexMap()

        if playMethod == .transcode {
            let audioStreams = mediaStreams.filter { $0.type == .audio && $0.isExternal != true }

            if let jellyfinIndex = audioStreams.first(where: { $0.index == selectedAudioStreamIndex })?.index {
                indexMap.setPlayerIndex(0, for: jellyfinIndex)
            }
        } else {
            let embeddedAudioStreams = mediaStreams.filter { $0.type == .audio && $0.isExternal != true }
            let embeddedSubtitleStreams = mediaStreams.filter { $0.type == .subtitle && $0.isExternal != true }

            for (playerIndex, stream) in embeddedAudioStreams.enumerated() {
                guard let jellyfinIndex = stream.index else { continue }

                indexMap.setPlayerIndex(playerIndex, for: jellyfinIndex)
            }

            for (playerIndex, stream) in embeddedSubtitleStreams.enumerated() {
                guard let jellyfinIndex = stream.index else { continue }

                indexMap.setPlayerIndex(playerIndex, for: jellyfinIndex)
            }
        }

        return indexMap
    }
}
