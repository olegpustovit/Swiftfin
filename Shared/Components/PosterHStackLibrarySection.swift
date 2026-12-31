//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import SwiftUI

struct PosterHStackLibrarySection<Library: PagingLibrary>: View
where Library.Element: LibraryElement, Library.Element: Poster {

    private enum FocusSection {

        case header
        case content
    }

    private struct HeaderButtonStyle: ButtonStyle {

        @ContentBuilder
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .opacity(configuration.isPressed ? 0.8 : 1)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
        }
    }

    @AdaptiveLayout
    private var viewLayout

    @FocusState
    private var focusedSection: FocusSection?

    @Router
    private var router

    @PlayMedia
    private var playMedia

    let group: PosterGroup<Library>
    let viewModel: PagingLibraryViewModel<Library>

    private func routeToLibrary() {
        router.route(to: .library(library: viewModel.library, displayTitle: group.displayTitle))
    }

    private var isHeaderFocused: Bool {
        focusedSection == .header
    }

    @ContentBuilder
    private var headerTitle: some View {
        Text(group.displayTitle)
            .font(.title3)
            .fontWeight(.semibold)
            .lineLimit(1)
    }

    @ContentBuilder
    private var sectionHeader: some View {
        headerTitle
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ContentBuilder
    var body: some View {
        if viewModel.elements.isNotEmpty {
            ContentGroupSection {
                PosterHStack(
                    elements: viewModel.elements.elements,
                    displayType: group.posterDisplayType,
                    size: group.posterSize,
                    seeAll: group.environment.isHeaderButtonEnabled ? routeToLibrary : nil
                ) { element, namespace in
                    if group.environment.playsItemsOnSelection,
                       let item = (element as? ItemEntry)?.snapshot,
                       item.isPlayable,
                       let intent = item.getPlaybackIntent(userSession: nil) {
                        playMedia(intent: intent)
                    } else {
                        element.libraryDidSelectElement(router: router, in: namespace)
                    }
                }
                .withViewContext(.isThumb)
                .focusSection()
                .focused($focusedSection, equals: .content)
            } header: {
                sectionHeader
                    .edgePadding(.horizontal)
                    .accessibilityAddTraits(.isHeader)
            }
            .focusSection()
            .defaultFocus(
                $focusedSection,
                .content,
                priority: .userInitiated
            )
            .accessibilityElement(children: .contain)
            .accessibilityLabel(group.displayTitle)
            .onAppear { UXSignposts.poster.emitEvent("PosterRowVisible") }
        } else if viewModel.state == .error {
            ContentGroupSection {
                StateContainer(phase: .failed(viewModel.error ?? ErrorMessage(L10n.unknownError)), retry: viewModel.refresh) {
                    EmptyView()
                } placeholder: {
                    PosterRowSkeleton(isLandscape: group.posterDisplayType == .landscape)
                }
            } header: {
                headerTitle.edgePadding(.horizontal)
            }
        } else if viewModel.state != .content {
            StateContainer(phase: .loading, retry: viewModel.refresh) {
                EmptyView()
            } placeholder: {
                PosterRowSkeleton(isLandscape: group.posterDisplayType == .landscape)
            }
        }
    }
}
