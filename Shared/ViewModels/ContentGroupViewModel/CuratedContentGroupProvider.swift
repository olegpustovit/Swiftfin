//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import JellyfinAPI
import SwiftUI

struct CuratedContentGroupProvider: ContentGroupProvider {

    let itemType: BaseItemKind
    var id: String {
        itemType == .movie ? "tab.movies" : "tab.shows"
    }

    var displayTitle: String {
        itemType.pluralDisplayTitle
    }

    @ContentGroupBuilder
    func makeGroups(environment: Empty) async throws -> [any ContentGroup] {
        let latest = PosterGroup(
            id: "\(id).latest",
            library: ItemLibrary(
                parent: BaseItemDto(name: displayTitle),
                staticFilters: .init(itemTypes: [itemType], sortBy: [.dateCreated], sortOrder: [.descending])
            ),
            displayTitle: L10n.recentlyAdded,
            posterDisplayType: .portrait
        )
        CuratedHeroGroup(id: "\(id).hero", viewModel: latest.viewModel)
        latest
        PosterGroup(
            id: "\(id).unplayed",
            library: ItemLibrary(
                parent: BaseItemDto(name: displayTitle),
                staticFilters: .init(itemTypes: [itemType], traits: [.isUnplayed])
            ),
            displayTitle: L10n.unplayed,
            posterDisplayType: .portrait
        )
        PosterGroup(id: "\(id).genres", library: GenresLibrary(), posterDisplayType: .square)
        BrowseAllGroup(id: "\(id).browse", itemType: itemType)
    }
}

private struct CuratedHeroGroup: ContentGroup {

    let id: String
    var viewModel: PagingLibraryViewModel<ItemLibrary>

    var _shouldBeResolved: Bool {
        viewModel.elements.isNotEmpty
    }

    @ContentBuilder
    func body(with viewModel: PagingLibraryViewModel<ItemLibrary>) -> some View {
        CinematicHero(items: Array(viewModel.elements.prefix(8)))
            .preference(key: ContentGroupCustomizationKey.self, value: .ignoreSafeAreaTop)
    }
}

private struct BrowseAllGroup: ContentGroup {

    let id: String
    let itemType: BaseItemKind

    @ContentBuilder
    func body(with viewModel: Empty) -> some View {
        BrowseAllButton(itemType: itemType)
    }

    private struct BrowseAllButton: View {

        @Router
        private var router
        let itemType: BaseItemKind

        @ContentBuilder
        var body: some View {
            Button(L10n.browseAll, systemImage: "square.grid.2x2") {
                router.route(to: .library(library: ItemLibrary(
                    parent: BaseItemDto(name: itemType.pluralDisplayTitle),
                    staticFilters: .init(itemTypes: [itemType])
                )))
            }
            .edgePadding(.horizontal)
        }
    }
}
