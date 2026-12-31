//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Observation
import SwiftUI

@MainActor
@Observable
final class TabCoordinator {

    struct SelectedEvent {

        let isRoot: Bool
        let isRepeat: Bool
    }

    typealias TabData = (
        item: TabItem,
        coordinator: NavigationCoordinator,
        publisher: TabItemSelectedPublisher
    )

    var selectedTabID: String! {
        didSet {
            guard let tab = tabs.first(property: \.item.id, equalTo: selectedTabID) else { return }

            tab.publisher.send(
                .init(
                    isRoot: tab.coordinator.path.isEmpty,
                    isRepeat: oldValue == selectedTabID
                )
            )
        }
    }

    private(set) var tabs: [TabData]

    func replaceTabs(_ items: [TabItem], preservingStacks: Bool = true) {
        let existing = Dictionary(uniqueKeysWithValues: tabs.map { ($0.item.id, $0) })
        tabs = items.map { item in
            if preservingStacks, let previous = existing[item.id] {
                return (item, previous.coordinator, previous.publisher)
            }
            return (item, NavigationCoordinator(), TabItemSelectedPublisher())
        }
        if !tabs.contains(where: { $0.item.id == selectedTabID }) {
            selectedTabID = tabs.first?.item.id
        }
    }

    init(@ArrayBuilder<TabItem> tabs: () -> [TabItem]) {
        let tabs = tabs()
        self.tabs = tabs.map { tab in
            (tab, NavigationCoordinator(), TabItemSelectedPublisher())
        }
        self.selectedTabID = tabs.first?.id
    }

    func route(to route: NavigationRoute, reset: Bool = false) async {
        guard !Task.isCancelled, let tab = tabs.first(where: { $0.item.id == "default-content-group-provider" }) else { return }

        selectedTabID = tab.item.id

        if reset {
            tab.coordinator.path = []
            tab.coordinator.presentedSheet = nil
            tab.coordinator.presentedFullScreen = nil
            await Task.yield()
        }

        guard !Task.isCancelled else { return }

        tab.coordinator.push(route)
    }
}
