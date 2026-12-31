//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import CollectionVGrid
import Defaults
import JellyfinAPI
import SwiftUI

struct PagingLibraryView<Library: PagingLibrary>: View where Library.Element: LibraryElement {

    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion

    private enum Focus: String {

        case firstElement = "pagingLibrary-firstElement"
    }

    typealias Element = Library.Element

    @AdaptiveLayout
    private var viewLayout

    @Default(.Customization.Library.rememberLayout)
    private var rememberIndividualLibraryStyle
    @Default(.Customization.Library.style)
    private var defaultLibraryStyle

    @Environment(\.frameForParentView)
    private var frameForParentView

    @Namespace
    private var namespace

    @Router
    private var router

    @State
    private var gridProxy = CollectionVGridProxy()
    @LazyState
    private var viewModel: PagingLibraryViewModel<Library>

    @LazyState
    private var focusCoordinator = FocusCoordinator(waitingFor: Focus.firstElement.rawValue)

    @StoredValue
    private var parentLibraryStyle: LibraryStyle

    @TabItemSelected
    private var tabItemSelected

    @ViewContextContains(.isTabRoot)
    private var isTabRoot

    private let displayTitle: String?

    private var libraryStyleOptions: LibraryStyleOptions {
        viewModel.libraryStyleOptions
    }

    private var libraryStyle: LibraryStyle {
        libraryStyleOptions.normalized(storedLibraryStyle)
    }

    private var isLibraryStyleSectionVisible: Bool {
        libraryStyleOptions.hasVisibleControls ||
            (
                libraryStyle.displayType == .list &&
                    libraryStyleOptions.displayTypes.contains(.list) &&
                    viewLayout.canAdjustLibraryListColumns
            )
    }

    private var storedLibraryStyle: LibraryStyle {
        rememberIndividualLibraryStyle ? parentLibraryStyle : defaultLibraryStyle
    }

    private var storedLibraryStyleBinding: Binding<LibraryStyle> {
        rememberIndividualLibraryStyle ? $parentLibraryStyle : $defaultLibraryStyle
    }

    init(library: Library, displayTitle: String? = nil) {
        self.displayTitle = displayTitle
        self._parentLibraryStyle = StoredValue(.User.libraryStyle(id: library.parent.pagingLibraryID))
        self._viewModel = LazyState(wrappedValue: PagingLibraryViewModel(library: library))
    }

    private func contentInsets(for frame: GeometryProxy) -> EdgeInsets {
        // When the header is hidden, the grid accounts for the top safe area.
        var insets = frame.safeAreaInsets
        insets.top = isTabRoot ? max(insets.top, frameForParentView[.tabView]?.safeAreaInsets.top ?? 0) : 0
        return insets + viewLayout.itemSpacing
    }

    @ContentBuilder
    private var elementsView: some View {
        GeometryReader { geometry in
            CollectionVGrid(
                uniqueElements: viewModel.displayedElements,
                layout: Element.layout(
                    for: libraryStyle,
                    options: libraryStyleOptions,
                    insets: contentInsets(for: geometry),
                    viewLayout: viewLayout.resolving(size: geometry.size)
                )
            ) { element in
                element.makeBody(libraryStyle: libraryStyle)
                    .if(element.id == viewModel.displayedElements.first?.id) { view in
                        view
                            .coordinatedFocus(Focus.firstElement.rawValue)
                            .environment(focusCoordinator)
                    }
            }
            .header(isVisible: !isTabRoot) {
                Text(displayTitle ?? viewModel.library.parent.displayTitle)
                    .font(.largeTitle)
                    .fontWeight(.bold)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, contentInsets(for: geometry).leading)
                    .padding(.trailing, contentInsets(for: geometry).trailing)
                    .padding(
                        .top,
                        max(geometry.safeAreaInsets.top, frameForParentView[.tabView]?.safeAreaInsets.top ?? 0) + viewLayout.itemSpacing
                    )
                    .accessibilityAddTraits(.isHeader)
            }
            .onReachedBottomEdge(offset: .offset(300)) {
                if viewModel.isSearchActive {
                    viewModel.getNextSearchPage()
                } else {
                    viewModel.getNextPage()
                }
            }
            .proxy(gridProxy)
            .onRefresh {
                await viewModel.background.refresh()
            }
            .contentInsetAdjustmentBehavior(.never)
            .ignoresSafeArea()
        }
        .scrollIndicators(.hidden)
        .withViewContext(.isListRowSeparatorVisible)
        .withViewContext(.isThumb)
        .onReceive(tabItemSelected) { event in
            if event.isRepeat, event.isRoot {
                gridProxy.scrollToTop(animated: true)
            }
        }
    }

    @ContentBuilder
    private var menuContent: some View {
        if isLibraryStyleSectionVisible {
            LibraryStyleSection(
                libraryStyle: storedLibraryStyleBinding,
                options: libraryStyleOptions,
                canAdjustListColumns: viewLayout.canAdjustLibraryListColumns
            )
        }

        viewModel.library.makeMenuContent(environment: $viewModel.environment)

        if let parent = viewModel.library.parent as? BaseItemDto {
            ShuffleButton(item: parent)
        }

        Button(L10n.random, systemImage: "dice.fill") {
            viewModel.getRandomItem()
        }
    }

    private var phase: ViewPhase {
        if viewModel.displayedElements.isNotEmpty {
            return .content
        }
        if viewModel.isSearchActive, viewModel.background.is(.searching) {
            return .loading
        }
        switch viewModel.state {
        case .initial, .refreshing: return .loading
        case .content: return .empty
        case .error: return .failed(viewModel.error ?? ErrorMessage(L10n.unknownError))
        }
    }

    @ContentBuilder
    private var libraryContent: some View {
        viewModel.library.makeLibraryBody(viewModel: viewModel) {
            StateContainer(phase: phase, retry: viewModel.refresh) {
                elementsView
            } placeholder: {
                ScreenSkeleton()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ContentBuilder
    private var libraryControls: some View {
        HStack(spacing: 24) {
            if let library = viewModel.library as? ItemLibrary {
                Button(L10n.sort, systemImage: "arrow.up.arrow.down") {
                    router.route(to: .filter(type: .sortBy, viewModel: library.filterViewModel))
                }
                .accessibilityIdentifier("librarySort")
                Menu(L10n.filters, systemImage: "line.3.horizontal.decrease") {
                    ForEach(library.filterViewModel.availableFilterTypes(from: ItemFilterType.allCases).filter { $0 != .sortBy }) { type in
                        Button(type.displayTitle, systemImage: type.systemImage) {
                            router.route(to: .filter(type: type, viewModel: library.filterViewModel))
                        }
                    }
                    viewModel.library.makeMenuContent(environment: $viewModel.environment)
                }
                .accessibilityIdentifier("libraryFilter")
            }
            if isLibraryStyleSectionVisible {
                Menu(L10n.layout, systemImage: "square.grid.2x2") {
                    LibraryStyleSection(
                        libraryStyle: storedLibraryStyleBinding,
                        options: libraryStyleOptions,
                        canAdjustListColumns: viewLayout.canAdjustLibraryListColumns
                    )
                }
                .accessibilityIdentifier("libraryLayout")
            }
            if let parent = viewModel.library.parent as? BaseItemDto {
                ShuffleButton(item: parent)
                    .accessibilityIdentifier("libraryShuffle")
            }
        }
        .buttonBorderShape(.capsule)
        .padding(.horizontal, viewLayout.edgePadding)
        .padding(.vertical, 16)
        .focusSection()
    }

    @ContentBuilder
    var body: some View {
        libraryContent
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: viewModel.background.is(.gettingNextPage))
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: viewModel.background.is(.searching))
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: viewModel.elements)
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: viewModel.searchElements)
            .navigationTitle(displayTitle ?? viewModel.library.parent.displayTitle)
            .safeAreaInset(edge: .top, alignment: .leading) { libraryControls }
            .errorAlert(viewModel.events)
            .toolbarVisibility(.hidden, for: .navigationBar)
            .onChange(of: viewModel.environment) {
                viewModel.refreshForEnvironmentChange()
            }
            .onChange(of: libraryStyle) {
                gridProxy.redraw()
            }
            .onChange(of: viewModel.state) { _, state in
                if state == .error || (state == .content && viewModel.displayedElements.isEmpty) {
                    focusCoordinator.resolveInitialFocus()
                }
            }
            .onReceive(viewModel.events) { event in
                if case let .gotRandomItem(element) = event {
                    element.libraryDidSelectElement(router: router, in: namespace)
                }
            }
            .onFirstAppear {
                viewModel.refresh()
            }
            .environment(focusCoordinator)
            .overlay(alignment: .topLeading) {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-libraryDiagnostics") {
                    AccessibilityDiagnosticView(identifier: "libraryDiagnostics", value: viewModel.pagingDiagnostics)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                }
                #endif
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    if let parent = viewModel.library.parent as? BaseItemDto {
                        ShuffleButton(item: parent)
                    }
                }
            }
    }
}
