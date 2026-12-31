//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import SwiftUI

struct PosterGroup<Library: PagingLibrary>: ContentGroup where Library.Element: LibraryElement, Library.Element: Poster {

    struct Environment: WithDefaultValue, WithViewContext {

        var isHeaderButtonEnabled: Bool = true
        var playsItemsOnSelection: Bool = false
        var viewContext: ViewContext = .init()

        static var `default`: Self {
            .init()
        }
    }

    let displayTitle: String
    let environment: Environment
    let id: String
    let library: Library
    let posterDisplayType: PosterDisplayType
    let posterSize: PosterDisplayType.Size
    var viewModel: PagingLibraryViewModel<Library>

    var _shouldBeResolved: Bool {
        viewModel.elements.isNotEmpty || viewModel.state != .content
    }

    init(
        id: String? = nil,
        library: Library,
        displayTitle: String? = nil,
        posterDisplayType: PosterDisplayType = .portrait,
        posterSize: PosterDisplayType.Size = .small,
        pageSize: Int = 20,
        environment: Environment
    ) {
        self.displayTitle = displayTitle ?? library.parent.displayTitle
        self.environment = environment
        self.id = id ?? "poster.\(String(reflecting: Library.self)).\(library.parent.pagingLibraryID)"
        self.library = library
        self.posterDisplayType = posterDisplayType
        self.posterSize = posterSize
        self.viewModel = .init(library: library, pageSize: min(max(pageSize, 1), 100))
    }

    init(
        id: String? = nil,
        library: Library,
        displayTitle: String? = nil,
        posterDisplayType: PosterDisplayType = .portrait,
        posterSize: PosterDisplayType.Size = .small,
        pageSize: Int = 20,
        _viewContext: ViewContext? = nil
    ) {
        self.init(
            id: id,
            library: library,
            displayTitle: displayTitle,
            posterDisplayType: posterDisplayType,
            posterSize: posterSize,
            pageSize: pageSize,
            environment: .init(viewContext: _viewContext ?? .init())
        )
    }

    @ContentBuilder
    func body(with viewModel: PagingLibraryViewModel<Library>) -> some View {
        PosterHStackLibrarySection(
            group: self,
            viewModel: viewModel
        )
        .withViewContext(environment.viewContext)
    }
}
