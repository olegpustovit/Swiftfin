//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Combine
import FactoryKit
import JellyfinAPI
import SwiftUI

struct MainTabView: View {

    @Injected(\.userSessionManager)
    private var userSessionManager
    @Toaster
    private var toast
    @LazyState
    private var tabCoordinator: TabCoordinator
    @SceneStorage("shell.selection")
    private var restoredTabID = "default-content-group-provider"
    @State
    private var loadedSession: ObjectIdentifier?

    @State
    private var routingVersion = 0
    @State
    private var routingTask: Task<Void, Never>?

    init() {
        _tabCoordinator = LazyState(wrappedValue: Self.defaultTabCoordinator)
    }

    private static var coreTabs: [TabItem] {
        [.search, .contentGroup(provider: DefaultContentGroupProvider()), .curated(.movie), .curated(.series), .libraries, .settings]
    }

    private static var defaultTabCoordinator: TabCoordinator {
        let coordinator = TabCoordinator { coreTabs }
        coordinator.selectedTabID = "default-content-group-provider"
        return coordinator
    }

    private var sessionID: ObjectIdentifier? {
        userSessionManager.currentSession.map(ObjectIdentifier.init)
    }

    private func routePendingDeepLink(_ deepLink: DeepLink?) {
        guard let deepLink, let session = userSessionManager.currentSession else { return }

        routingVersion += 1
        let version = routingVersion
        routingTask?.cancel()

        routingTask = Task { @MainActor in
            do {
                let route = try await deepLink.route(session: session)
                guard !Task.isCancelled,
                      version == routingVersion,
                      session === userSessionManager.currentSession else { return }

                await tabCoordinator.route(to: route, reset: true)
            } catch is CancellationError {
            } catch {
                toast.present(error.localizedDescription, systemName: "exclamationmark.triangle")
            }
        }
    }

    @ContentBuilder
    private func tabRoot(_ tab: TabCoordinator.TabData) -> some View {
        NavigationInjectionView(coordinator: tab.coordinator) {
            tab.item.content.withViewContext(.isTabRoot)
        }
        .id(sessionID)
        .environment(tabCoordinator)
        .environment(\.tabItemSelected, tab.publisher)
    }

    /// The standard tvOS top tab bar: it hides as content scrolls and returns when focus
    /// moves back to the top, so the Home hero gets the whole screen.
    @ContentBuilder
    private var shell: some View {
        TabView(selection: $tabCoordinator.selectedTabID) {
            ForEach(tabCoordinator.tabs, id: \.item.id) { tab in
                Tab(value: tab.item.id, role: tab.item.id == "search" ? .search : nil) {
                    GeometryReader { _ in tabRoot(tab) }.trackingFrame(for: .tabView)
                } label: {
                    Label(tab.item.displayTitle, systemImage: tab.item.systemImage)
                }
            }
        }
        .tabViewStyle(.tabBarOnly)
    }

    @ContentBuilder
    var body: some View {
        shell
            .overlay(alignment: .topLeading) {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-navigationDiagnostics") {
                    let selected = tabCoordinator.tabs.first { $0.item.id == tabCoordinator.selectedTabID }
                    AccessibilityDiagnosticView(
                        identifier: "tabNavigationDiagnostics",
                        value: "\(selected?.item.id ?? "")|\(selected?.item.displayTitle ?? "")"
                    )
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
                }
                #endif
            }
            .task(id: sessionID) {
                let restore = restoredTabID
                if loadedSession != nil, loadedSession != sessionID {
                    routingTask?.cancel()
                    routingVersion += 1
                    tabCoordinator.replaceTabs(Self.coreTabs, preservingStacks: false)
                }
                loadedSession = sessionID
                let routeVersion = routingVersion
                routePendingDeepLink(userSessionManager.consumePendingDeepLink())
                if routeVersion == routingVersion, tabCoordinator.tabs.contains(where: { $0.item.id == restore }) {
                    tabCoordinator.selectedTabID = restore
                }
            }
            .onChange(of: tabCoordinator.selectedTabID) { _, selection in
                if let selection {
                    restoredTabID = selection
                }
            }
            .onChange(of: userSessionManager.pendingDeepLink) {
                routePendingDeepLink(userSessionManager.consumePendingDeepLink())
            }
            .onReceive(userSessionManager.currentSession?.itemActionErrors.eraseToAnyPublisher() ?? Combine.Empty()
                .eraseToAnyPublisher()) { error in
                    toast.present(error.localizedDescription, systemName: "exclamationmark.triangle")
            }
            .onReceive(userSessionManager.routePublisher) { route in
                Task { @MainActor in await tabCoordinator.route(to: route) }
            }
            .background(alignment: .top) { FocusedPosterCinematicBackgroundView() }
    }
}
