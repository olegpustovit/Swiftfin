//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import JellyfinAPI
import SwiftUI

// TODO: selected icon
@MainActor
struct TabItem: Displayable, @MainActor Identifiable, @MainActor Hashable {

    let content: AnyView
    let displayTitle: String
    let id: String
    let systemImage: String

    init(
        id: String,
        title: String,
        systemImage: String,
        @ContentBuilder content: () -> some View
    ) {
        self.content = AnyView(content())
        self.id = id
        self.displayTitle = title
        self.systemImage = systemImage
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
    }
}

extension TabItem {

    static func userLibrary(_ library: BaseItemDto) -> TabItem {
        TabItem(id: "tab.library.\(library.id ?? library.displayTitle)", title: library.displayTitle, systemImage: library.systemImage) {
            PagingLibraryView(library: ItemLibrary(parent: library))
        }
    }

    static func curated(_ kind: BaseItemKind) -> TabItem {
        let provider = CuratedContentGroupProvider(itemType: kind)
        return TabItem(id: provider.id, title: provider.displayTitle, systemImage: kind == .movie ? "film" : "tv") {
            ContentGroupView(provider: provider)
        }
    }

    static var adminDashboard: TabItem {
        TabItem(
            id: "admin-dashboard",
            title: L10n.dashboard,
            systemImage: "server.rack"
        ) {
            EmptyView()
        }
    }

    static func contentGroup(
        provider: some ContentGroupProvider
    ) -> TabItem {
        TabItem(
            id: provider.id,
            title: provider.displayTitle,
            systemImage: "house.fill"
        ) {
            ContentGroupView(provider: provider)
        }
    }

    static func item(id: String, displayTitle: String) -> TabItem {
        let item = BaseItemDto(id: id, name: displayTitle)
        let provider = ItemContentGroupProvider(item: item)

        return TabItem(
            id: id,
            title: displayTitle,
            systemImage: item.systemImage
        ) {
            ItemView(provider: provider)
        }
    }

    static func library(
        id: String,
        title: String,
        systemName: String,
        filters: ItemFilterCollection
    ) -> TabItem {
        TabItem(
            id: id,
            title: title,
            systemImage: systemName
        ) {
            PagingLibraryView(
                library: ItemLibrary(
                    parent: BaseItemDto(name: title),
                    staticFilters: filters
                )
            )
            .if(ViewLayout.platformDefault.isLarge) { view in
                view.toolbar(.hidden, for: .navigationBar)
            }
        }
    }

    static var media: TabItem {
        TabItem(
            id: "media",
            title: L10n.media,
            systemImage: "rectangle.stack.fill"
        ) {
            PagingLibraryView(library: UserViewLibrary())
                .if(ViewLayout.platformDefault.isLarge) { view in
                    view.toolbar(.hidden, for: .navigationBar)
                }
        }
    }

    /// All libraries as large cards, replacing the per-library sidebar entries.
    static var libraries: TabItem {
        TabItem(
            id: "libraries",
            title: L10n.library,
            systemImage: "square.stack.fill"
        ) {
            PagingLibraryView(library: UserViewLibrary())
                .toolbar(.hidden, for: .navigationBar)
        }
    }

    static var liveTV: TabItem {
        TabItem(
            id: "live-tv",
            title: L10n.liveTV,
            systemImage: "play.tv"
        ) {
            NavigationRoute.liveTV.destination
        }
    }

    static var search: TabItem {
        TabItem(
            id: "search",
            title: L10n.search,
            systemImage: "magnifyingglass"
        ) {
            SearchView()
                .if(ViewLayout.platformDefault.isLarge) { view in
                    view.toolbar(.hidden, for: .navigationBar)
                }
        }
    }

    static var settings: TabItem {
        TabItem(
            id: "settings",
            title: L10n.settings,
            systemImage: "gearshape"
        ) {
            SettingsView()
        }
    }
}
