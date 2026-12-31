//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import FactoryKit
import SwiftUI

struct RootView: View {

    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion

    @LazyState
    private var rootCoordinator: RootCoordinator = .init()

    @ContentBuilder
    var body: some View {
        StateContainer(phase: phase, retry: rootCoordinator.start) {
            UserSessionRootView()
        } placeholder: {
            ScreenSkeleton()
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: rootCoordinator.state)
        .task {
            rootCoordinator.start()
        }
        .modifier(DeepLinkReceiver(isReady: rootCoordinator.state == .ready))
        .modifier(RootContainerModifier())
    }

    private var phase: ViewPhase {
        switch rootCoordinator.state {
        case .initial: .loading
        case .error: .failed(rootCoordinator.error ?? ErrorMessage(L10n.unknownError))
        case .ready: .content
        }
    }
}

/// Capture launch URLs before startup has constructed the signed-in shell.
private struct DeepLinkReceiver: ViewModifier {

    @Environment(\.localUserAuthenticationAction)
    private var authenticationAction

    @Injected(\.userSessionManager)
    private var userSessionManager

    @State
    private var pendingURL: URL?

    let isReady: Bool

    private var canRoute: Bool {
        isReady && userSessionManager.state != .initial
    }

    @ContentBuilder
    func body(content: Content) -> some View {
        content
            .onOpenURL { pendingURL = $0 }
            .task(id: canRoute ? pendingURL : nil) {
                guard canRoute, let url = pendingURL, let authenticationAction else { return }

                await userSessionManager.handleOpenURL(url, authenticationAction: authenticationAction)
                if pendingURL == url {
                    pendingURL = nil
                }
            }
    }
}

private struct RootContainerModifier: ViewModifier {

    @ContentBuilder
    func body(content: Content) -> some View {
        content
            .modifier(LocalUserAuthenticationModifier())
            .modifier(OverlayToastModifier())
            .modifier(ThemePreferencesModifier())
    }
}
