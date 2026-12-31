//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import FactoryKit
import SwiftUI

struct ProfileSwitcherView: View {

    @Injected(\.userSessionManager)
    private var manager
    @Environment(\.localUserAuthenticationAction)
    private var authenticationAction
    @Router
    private var router
    @LazyState
    private var viewModel = SelectUserViewModel()
    @State
    private var allServers = false
    @State
    private var isSwitching = false
    @State
    private var isAuthenticating = false

    private var profiles: [UserState] {
        StoredValues[.User.users]
            .filter { allServers || $0.serverID == manager.currentSession?.server.id }
            .sorted { $0.username.localizedStandardCompare($1.username) == .orderedAscending }
    }

    private func select(_ user: UserState) {
        guard !isSwitching, !isAuthenticating else { return }

        isAuthenticating = true

        Task { @MainActor in
            defer { isAuthenticating = false }
            do {
                guard let authenticationAction else { throw UserSessionManager.AuthenticationError.missingAuthenticationAction }

                let policy = try await authenticationAction(
                    policy: user.accessPolicy,
                    reason: user.accessPolicy.authenticateReason(user: user)
                )
                let pin = (policy as? PinEvaluatedUserAccessPolicy)?.pin ?? ""
                await viewModel.signIn(user, pin: pin)
            } catch is CancellationError {
            } catch {
                await viewModel.error(error)
            }
        }
    }

    @ContentBuilder
    var body: some View {
        ScrollView {
            VStack(spacing: 64) {
                Text(L10n.whoIsWatching).font(.largeTitle.bold())
                ScrollView(.horizontal) {
                    HStack(spacing: 56) {
                        ForEach(profiles) { user in
                            if let server = StoredValues[.Server.servers].first(where: { $0.id == user.serverID }) {
                                Button { select(user) } label: {
                                    UserProfileImage(userID: user.id, source: user.profileImageSource(client: server.client))
                                        .frame(width: 200, height: 200)
                                    Text(user.username).font(.headline)
                                    if allServers {
                                        Text(server.name).font(.caption)
                                    }
                                }
                                .buttonStyle(.borderless)
                                .buttonBorderShape(.circle)
                                .accessibilityIdentifier("profile.\(user.id)")
                            }
                        }
                        if let server = manager.currentSession?.server {
                            Button(L10n.addUser, systemImage: "plus.circle") {
                                router.route(to: .userSignIn(server: server))
                            }
                        }
                    }
                    .padding(60)
                }
                HStack(spacing: 32) {
                    Button(L10n.switchServer, systemImage: "server.rack") { allServers.toggle() }
                    Button(L10n.signOut, role: .destructive) {
                        Task { await manager.signOut(reason: .explicit) }
                    }
                    Button(L10n.cancel, role: .cancel) { router.dismiss() }
                }
            }
            .padding(80)
        }
        .disabled(isSwitching || isAuthenticating)
        .onReceive(viewModel.events) { event in
            guard case let .signedIn(user) = event else { return }

            isSwitching = true
            Task { @MainActor in
                defer { isSwitching = false }
                do {
                    try await manager.signIn(userID: user.id)
                    router.dismiss()
                } catch {
                    await viewModel.error(error)
                }
            }
        }
        .actionErrors(viewModel.core.errorPublisher)
    }
}
