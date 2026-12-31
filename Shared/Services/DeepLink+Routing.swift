//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import FactoryKit
import JellyfinAPI

@MainActor
extension DeepLink {

    func route(session: UserSession) async throws -> NavigationRoute {
        switch destination {
        case let .item(id):
            return .item(id: id)

        case let .library(id):
            let entry = try await session.getFullItem(id: id)
            try Task.checkCancellation()
            return .library(library: ItemLibrary(parent: entry.snapshot))

        case let .play(id):
            let entry = try await session.getFullItem(id: id)
            let provider = ItemContentGroupProvider(item: entry.snapshot)
            guard let intent = try await provider.resolvePlaybackIntent(for: entry.snapshot, userSession: session) else {
                throw ErrorMessage(L10n.unableToLoadThisItem)
            }

            try Task.checkCancellation()
            guard Container.shared.currentUserSession() === session else { throw CancellationError() }

            let playback = Container.shared.mediaPlayerManager().play(intent: intent, userSession: session)
            return .videoPlayer(session: playback)
        }
    }
}
