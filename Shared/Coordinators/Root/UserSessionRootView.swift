//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Defaults
import FactoryKit
import SwiftUI

struct UserSessionRootView: View {

    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion

    @Injected(\.userSessionManager)
    private var userSessionManager

    @ContentBuilder
    var body: some View {
        ZStack {
            switch userSessionManager.state {
            case .initial:
                StateContainer(phase: .loading, retry: {}) {
                    EmptyView()
                } placeholder: { ScreenSkeleton() }

            case .signedOut:
                NavigationInjectionView(coordinator: .init()) {
                    SelectUserView()
                }

            case .signedIn:
                PosterPreferencesEnvironment {
                    MainTabView()
                }
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: userSessionManager.state)
        .task {
            await userSessionManager.start()
        }
    }
}

private struct PosterPreferencesEnvironment<Content: View>: View {

    @Default(.Customization.Poster.configuration)
    private var posterConfiguration

    let content: Content

    init(@ContentBuilder content: () -> Content) {
        self.content = content()
    }

    @ContentBuilder
    var body: some View {
        content
            .environment(\.posterConfiguration, posterConfiguration)
    }
}
