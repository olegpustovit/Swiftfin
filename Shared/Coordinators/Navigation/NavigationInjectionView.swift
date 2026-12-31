//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import SwiftUI
import Transmission

// TODO: have full screen zoom presentation zoom from/to center
//       - probably need to make mock view with matching ids

struct PresentationControllerShouldDismissPreferenceKey: PreferenceKey {

    static var defaultValue: Bool = true

    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = nextValue()
    }
}

struct NavigationInjectionView: View {

    @LazyState
    private var coordinator: NavigationCoordinator

    @State
    private var isPresentationInteractive: Bool = true

    private let content: AnyView

    init(
        coordinator: @autoclosure @escaping () -> NavigationCoordinator,
        @ContentBuilder content: @escaping () -> some View
    ) {
        _coordinator = LazyState(wrappedValue: coordinator())
        self.content = AnyView(content())
    }

    @ContentBuilder
    var body: some View {
        NavigationStack(path: $coordinator.path) {
            content
                .trackingFrame(for: .layoutContainer)
                .modifier(NavigationPresentationHost(coordinator: coordinator, isActive: coordinator.path.isEmpty))
                .navigationDestination(for: NavigationRoute.self) { route in
                    route.destination
                        .trackingFrame(for: .layoutContainer)
                        .modifier(NavigationPresentationHost(coordinator: coordinator, isActive: coordinator.path.last?.id == route.id))
                        .removingViewContext(.isTabRoot)
                        .environment(
                            \.router,
                            .init(
                                navigationCoordinator: coordinator,
                                isRootOfPath: false
                            )
                        )
                }
        }
        .trackingFrame(for: .navigationStack)
        .environment(
            \.router,
            .init(
                navigationCoordinator: coordinator,
                isRootOfPath: true
            )
        )
        .environment(coordinator)
    }
}

/// Presents modals from the visible destination of the navigation stack.
private struct NavigationPresentationHost: ViewModifier {

    @Bindable
    var coordinator: NavigationCoordinator
    let isActive: Bool

    private var sheet: Binding<NavigationCoordinator.PresentedRoute?> {
        Binding(get: { isActive ? coordinator.presentedSheet : nil }, set: {
            if isActive {
                coordinator.presentedSheet = $0
            }
        })
    }

    private var fullScreen: Binding<NavigationCoordinator.PresentedRoute?> {
        Binding(get: { isActive ? coordinator.presentedFullScreen : nil }, set: {
            if isActive {
                coordinator.presentedFullScreen = $0
            }
        })
    }

    @ContentBuilder
    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: sheet) { presented in
                NavigationInjectionView(coordinator: presented.coordinator) {
                    presented.route.destination.removingViewContext(.isTabRoot)
                }
                .transformEnvironment(\.frameForParentView) { $0[.tabView] = nil }
                .background(.regularMaterial)
            }
            .fullScreenCover(item: fullScreen) { presented in
                NavigationInjectionView(coordinator: presented.coordinator) {
                    presented.route.destination.removingViewContext(.isTabRoot)
                }
                .transformEnvironment(\.frameForParentView) { $0[.tabView] = nil }
            }
    }
}
