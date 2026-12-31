//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Combine
import Foundation
import JellyfinAPI

@MainActor
@Observable
final class MediaSegmentObserver: MediaSessionObserver, VideoPlayerOverlayActionProviding {

    typealias Loader = @MainActor (String, UserSession) async throws -> [MediaSegmentDto]

    let id = "mediaSegments"
    private weak var item: MediaPlayerItem?
    private let load: Loader
    private weak var mediaSession: MediaSession?
    private(set) var segments: [MediaSegment] = []

    @ObservationIgnored
    private var request: AnyCancellable?

    init(load: @escaping Loader = { itemID, session in
        try await session.send(Paths.getItemSegments(itemID: itemID)).value.items ?? []
    }) {
        self.load = load
    }

    func observe(_ mediaSession: MediaSession) -> AnyCancellable {
        self.mediaSession = mediaSession
        item = mediaSession.playbackItem

        if let item,
           !item.baseItem.isLiveStream,
           item.baseItem.mediaType != .audio,
           let itemID = item.baseItem.id {
            let session = mediaSession.userSession

            request = Task { [weak self, weak item, load] in
                do {
                    let values = try await load(itemID, session)
                    guard !Task.isCancelled, let self, let item, self.mediaSession?.playbackItem === item else { return }

                    segments = MediaSegment.segments(from: values, itemID: itemID)
                } catch {
                    guard !Task.isCancelled else { return }

                    self?.mediaSession?.logger.debug("Media segments unavailable: \(error.localizedDescription)")
                }
            }
            .asAnyCancellable()
        }

        return AnyCancellable { [self] in
            MainActor.assumeIsolated {
                request = nil
                segments = []
                self.mediaSession = nil
                item = nil
            }
        }
    }

    func activeOutro(at position: Duration, duration: Duration?) -> MediaSegment? {
        segments.first { $0.type == .outro && $0.skipTarget(at: position, duration: duration) != nil }
    }

    var overlayActions: [VideoPlayerOverlayAction] {
        guard let mediaSession,
              let item,
              mediaSession.playbackItem === item,
              mediaSession.state == .playback,
              !mediaSession.isSeeking else { return [] }

        let duration = mediaSession.playbackState.duration ?? mediaSession.item.runtime

        if let outro = activeOutro(at: mediaSession.seconds, duration: duration),
           let next = mediaSession.queue?.nextItem,
           let nextID = next.item.id {
            let title = next.item.type == .episode ? L10n.nextEpisode : L10n.nextItem
            return [VideoPlayerOverlayAction(id: "next:\(outro.id):\(nextID)", title: title, systemImage: "forward.fill") { [
                weak self,
                weak item
            ] in
                guard let self,
                      let mediaSession = self.mediaSession,
                      let item,
                      mediaSession.playbackItem === item,
                      mediaSession.state == .playback,
                      mediaSession.canControlPlayback,
                      !mediaSession.isSeeking,
                      let next = mediaSession.queue?.nextItem,
                      next.item.id == nextID,
                      self.activeOutro(
                          at: mediaSession.seconds,
                          duration: mediaSession.playbackState.duration ?? mediaSession.item.runtime
                      ) != nil else { return }

                mediaSession.playNewItem(intent: next, startPlaying: true)
            }]
        }

        guard mediaSession.canSeek,
              let segment = segments.first(where: {
                  $0.skipTarget(at: mediaSession.seconds, duration: duration) != nil
              }) else { return [] }

        guard let title = segment.skipTitle else { return [] }

        return [VideoPlayerOverlayAction(id: segment.id, title: title, systemImage: "forward.end.fill") { [
            weak self,
            weak item
        ] in
            guard let self,
                  let mediaSession = self.mediaSession,
                  let item,
                  self.item === item,
                  mediaSession.playbackItem === item,
                  mediaSession.state == .playback,
                  mediaSession.canSeek,
                  !mediaSession.isSeeking,
                  let target = segment.skipTarget(
                      at: mediaSession.seconds,
                      duration: mediaSession.playbackState.duration ?? mediaSession.item.runtime
                  ) else { return }

            mediaSession.seek(to: target)
        }]
    }
}

#if DEBUG
extension MediaSegmentObserver {

    /// UI tests: `JF_MEDIA_SEGMENTS="Recap:5-30,Outro:160-179"` (seconds) replaces the
    /// server's segments for every played item, since the test server has no segment provider.
    static var fixtureLoader: Loader? {
        guard let spec = ProcessInfo.processInfo.environment["JF_MEDIA_SEGMENTS"] else { return nil }

        return { itemID, _ in
            spec.split(separator: ",").enumerated().compactMap { offset, entry in
                let parts = entry.split(separator: ":")
                let bounds = parts.last?.split(separator: "-").compactMap { Int($0) } ?? []
                guard parts.count == 2, bounds.count == 2, let type = MediaSegmentType(rawValue: String(parts[0])) else { return nil }

                return MediaSegmentDto(
                    endTicks: bounds[1] * 10_000_000,
                    id: "fixture-\(offset)",
                    itemID: itemID,
                    startTicks: bounds[0] * 10_000_000,
                    type: type
                )
            }
        }
    }
}
#endif
