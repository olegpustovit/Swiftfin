//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import JellyfinAPI
import SwiftUI

struct CinematicSelectionContentGroup: ContentGroup {

    let id = "cinematic-selection"
    var viewModel: CinematicSelectionContentGroupViewModel

    var _shouldBeResolved: Bool {
        viewModel.hasContent
    }

    init(
        resumeLibrary: ResumeItemsLibrary,
        recentlyAddedLibrary: RecentlyAddedLibrary
    ) {
        self.viewModel = CinematicSelectionContentGroupViewModel(
            resumeLibrary: resumeLibrary,
            recentlyAddedLibrary: recentlyAddedLibrary
        )
    }

    @ContentBuilder
    func body(with viewModel: CinematicSelectionContentGroupViewModel) -> some View {
        SelectionView(viewModel: viewModel)
    }

    private struct SelectionView: View {

        @Environment(\.frameForParentView)
        private var frameForParentView

        @Router
        private var router

        @PlayMedia
        private var playMedia

        var viewModel: CinematicSelectionContentGroupViewModel

        private var parentFrame: CGRect {
            frameForParentView[.scrollView, default: .zero].frame
        }

        private func itemSelectorImageSource(for item: BaseItemDto) -> ImageSource? {
            if item.type == .episode {
                item.imageSource(
                    .logo,
                    itemID: item.parentLogoItemID,
                    tag: item.parentLogoImageTag,
                    environment: ImageSourceOptions(maxHeight: CinematicSelectionLayout.logoMaxHeight)
                )
            } else {
                item.imageSource(
                    .logo,
                    itemID: item.id,
                    environment: ImageSourceOptions(maxHeight: CinematicSelectionLayout.logoMaxHeight)
                )
            }
        }

        @ContentBuilder
        var body: some View {
            let items = viewModel.hasResumeItems ? viewModel.resumeViewModel.elements.elements : viewModel.recentlyAddedViewModel.elements
                .elements

            CinematicHero(items: items)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(viewModel.hasResumeItems ? L10n.continue : L10n.recentlyAdded)
                .accessibilityIdentifier("homeHero")
                .preference(
                    key: ContentGroupCustomizationKey.self,
                    value: .ignoreSafeAreaTop
                )
        }
    }
}

struct CinematicRecentlyAddedContentGroup: ContentGroup {

    let id = "cinematic-recently-added"
    var viewModel: CinematicSelectionContentGroupViewModel

    var _shouldBeResolved: Bool {
        viewModel.recentlyAddedViewModel.elements.isNotEmpty || viewModel.recentlyAddedViewModel.state != .content
    }

    @ContentBuilder
    func body(with viewModel: CinematicSelectionContentGroupViewModel) -> some View {
        PosterHStackLibrarySection(
            group: viewModel.recentlyAddedGroup,
            viewModel: viewModel.recentlyAddedViewModel
        )
    }
}

struct CinematicUpNextContentGroup: ContentGroup {

    let id = "home.up-next"
    var viewModel: CinematicSelectionContentGroupViewModel

    var _shouldBeResolved: Bool {
        viewModel.hasResumeItems || viewModel.resumeViewModel.state != .content
    }

    @ContentBuilder
    func body(with viewModel: CinematicSelectionContentGroupViewModel) -> some View {
        PosterHStackLibrarySection(group: viewModel.resumeGroup, viewModel: viewModel.resumeViewModel)
            .withViewContext(.isInResume)
            .accessibilityIdentifier("upNext")
    }
}

@Observable
final class CinematicSelectionContentGroupViewModel: ViewModel, WithRefresh {

    struct Background: WithRefresh {

        var viewModel: CinematicSelectionContentGroupViewModel

        func refresh() {
            Task { await refresh() }
        }

        func refresh() async {
            async let resume: Void = viewModel.resumeViewModel.background.refresh()
            async let recentlyAdded: Void = viewModel.recentlyAddedViewModel.background.refresh()
            _ = await (resume, recentlyAdded)
        }
    }

    let recentlyAddedGroup: PosterGroup<RecentlyAddedLibrary>
    let resumeGroup: PosterGroup<ResumeItemsLibrary>

    var resumeViewModel: PagingLibraryViewModel<ResumeItemsLibrary> {
        resumeGroup.viewModel
    }

    var background: Background {
        Background(viewModel: self)
    }

    var hasContent: Bool {
        hasResumeItems || recentlyAddedViewModel.elements.isNotEmpty
    }

    var hasResumeItems: Bool {
        resumeViewModel.elements.isNotEmpty
    }

    var recentlyAddedViewModel: PagingLibraryViewModel<RecentlyAddedLibrary> {
        recentlyAddedGroup.viewModel
    }

    init(
        resumeLibrary: ResumeItemsLibrary,
        recentlyAddedLibrary: RecentlyAddedLibrary
    ) {
        self.resumeGroup = PosterGroup(
            id: "home.up-next",
            library: resumeLibrary,
            displayTitle: L10n.nextUp,
            posterDisplayType: .landscape,
            environment: .init(playsItemsOnSelection: true, viewContext: .isInResume)
        )
        self.recentlyAddedGroup = PosterGroup(library: recentlyAddedLibrary)

        super.init()
    }

    func refresh() {
        Task {
            await refresh()
        }
    }

    func refresh() async {
        async let resume: Void = resumeViewModel.refresh()
        async let recentlyAdded: Void = recentlyAddedViewModel.refresh()

        _ = await (resume, recentlyAdded)
    }
}

private enum CinematicSelectionLayout {

    static let logoMaxHeight: CGFloat = 100
}
