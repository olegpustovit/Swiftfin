//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Defaults
import SwiftUI

struct SearchView: View {

    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion

    @Router
    private var router
    @Toaster
    private var toast
    @StoredValue(.User.recentSearches)
    private var recentSearches

    @AdaptiveLayout
    private var viewLayout

    @Default(.Customization.Search.enabledDrawerFilters)
    private var enabledDrawerFilters

    @FocusState
    private var isSearchFocused: Bool

    @FocusState
    private var focusedFilter: FilterTrack.FocusTarget?

    @LazyState
    private var viewModel = SearchViewModel()

    @LazyState
    private var focusCoordinator: FocusCoordinator = .init()

    @TabItemSelected
    private var tabItemSelected

    @ContentBuilder
    private var suggestionsView: some View {
        VStack(alignment: .leading, spacing: 28) {
            if recentSearches.isNotEmpty {
                Text(L10n.recentSearches).font(.title3.bold()).edgePadding(.horizontal)
                ScrollView(.horizontal) {
                    HStack(spacing: 20) {
                        ForEach(recentSearches, id: \.self) { query in
                            Button(query) { viewModel.query = query }
                        }
                    }
                    .edgePadding(.horizontal)
                }
            }
            Text(L10n.trending).font(.title3.bold()).edgePadding(.horizontal)
            PosterHStack(elements: viewModel.suggestions, displayType: .portrait, size: .small) { item, namespace in
                rememberSearch()
                router.route(to: .item(item: item), in: namespace)
            }
        }
    }

    private func rememberSearch() {
        guard let query = viewModel.query.nilIfBlank else { return }

        recentSearches = Array(([query] + recentSearches.filter { $0 != query }).prefix(10))
    }

    @ContentBuilder
    private var contentView: some View {
        ScrollView {
            VStack(spacing: 0) {
                if enabledDrawerFilters.isNotEmpty {
                    let availableTypes = viewModel.filterViewModel.availableFilterTypes(from: enabledDrawerFilters)

                    ScrollView(.horizontal) {
                        HStack(spacing: 20) {
                            FilterTrack(focus: $focusedFilter, types: availableTypes, viewModel: viewModel.filterViewModel)
                        }
                    }
                    .scrollClipDisabled()
                    .scrollIndicators(.hidden)
                    .frame(height: FilterTrack.metrics(for: viewLayout).minimumHeight)
                    .coordinatedFocusScope(
                        $focusedFilter,
                        values: availableTypes.map(FilterTrack.FocusTarget.filter)
                            .appending(.options, if: viewModel.filterViewModel.hasFilterOptions)
                    )
                    .edgePadding(.horizontal)
                    .padding(.vertical, viewLayout.itemSpacing)
                }

                Group {
                    if viewModel.canSearch {
                        if viewModel.isEmpty {
                            if viewModel.state == .error {
                                StateContainer(
                                    phase: .failed(viewModel.error ?? ErrorMessage(L10n.unknownError)),
                                    retry: { viewModel.search(filters: viewModel.filterViewModel.currentFilters) }
                                ) {
                                    EmptyView()
                                } placeholder: { PosterRowSkeleton() }
                            } else if viewModel.state == .searching {
                                StateContainer(phase: .loading, retry: {}) {
                                    EmptyView()
                                } placeholder: { PosterRowSkeleton() }
                            } else {
                                ContentUnavailableView.search(text: viewModel.query)
                            }
                        } else {
                            ContentGroupVStack(
                                groups: viewModel.itemContentGroupViewModel.groups
                            )
                        }
                    } else {
                        suggestionsView
                    }
                }
                .frame(maxWidth: .infinity)
                .focusSection()
            }
        }
        .ignoresSafeArea(edges: viewLayout.scrollContentEdges(extendsTop: false))
        .defaultScrollAnchor(viewLayout.isLarge || viewModel.canSearch ? .top : .center, for: .alignment)
        .scrollIndicators(.hidden)
    }

    @ContentBuilder
    var body: some View {
        ZStack {
            switch viewModel.state {
            case .error:
                contentView

            case .initial:
                contentView

            case .searching:
                contentView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: viewModel.state)
        .ignoresSafeArea(.keyboard)
        .navigationTitle(L10n.search)
        .toolbarTitleDisplayMode(.inline)
        .onReceive(tabItemSelected) { event in
            if event.isRepeat, event.isRoot {
                isSearchFocused = true
            }
        }
        .onFirstAppear {
            viewModel.getSuggestions()
        }
        .searchable(
            text: $viewModel.query,
            prompt: L10n.search
        )
        .searchFocused($isSearchFocused)
        .onSubmit(of: .search) { rememberSearch() }
        .onChange(of: viewModel.state) { _, state in
            if state == .error, let error = viewModel.error {
                toast.present(error.localizedDescription, systemName: "exclamationmark.triangle")
            }
        }
        .environment(focusCoordinator)
        .modifier(SearchSafeAreaModifier())
    }
}
