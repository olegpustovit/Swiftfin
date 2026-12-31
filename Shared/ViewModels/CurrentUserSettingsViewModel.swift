//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Foundation
import JellyfinAPI
import Observation

/// Playback preferences for the signed-in user. Does not expose server
/// administration, policies, other users or server library management.
@MainActor
@StatefulObservable
@Observable
final class CurrentUserSettingsViewModel: ViewModel {

    @CasePathable
    enum Action {

        case refresh
        case updateConfiguration(UserConfiguration)

        var transition: Transition {
            switch self {
            case .refresh:
                .to(.initial, then: .content).whenBackground(.refreshing)
            case .updateConfiguration:
                .background(.updating)
            }
        }
    }

    enum BackgroundState {

        case refreshing
        case updating
    }

    enum Event {

        case updated
    }

    enum State {

        case initial
        case content
        case error
    }

    @ObservationIgnored

    @SharedUser
    private(set) var user: UserDto

    init(user: UserDto) {
        self.user = user
        super.init()
    }

    @Function(\Action.Cases.refresh)
    private func _refresh() async throws {
        let session = try requireUserSession()
        $user = try await session.getUser(id: session.user.id)
    }

    @Function(\Action.Cases.updateConfiguration)
    private func _updateConfiguration(_ configuration: UserConfiguration) async throws {
        let session = try requireUserSession()
        try await session.send(Paths.updateUserConfiguration(userID: session.user.id, configuration))
        $user = try await session.getUser(id: session.user.id)
        events.send(.updated)
    }
}
