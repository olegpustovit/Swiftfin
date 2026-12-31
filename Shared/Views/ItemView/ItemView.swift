//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Defaults
import SwiftUI

// TODO: Add scrollTargetLayout and scrollTargetBehavior to the scroll views.

struct ItemView: View {

    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion

    enum Component {

        static let header = "itemView-header"
        static let menu = "itemView-menu"
        static let play = "itemView-play"
    }

    @AdaptiveLayout
    private var viewLayout

    @Default(.Customization.itemViewType)
    private var itemViewType

    @Environment(\.frameForParentView)
    private var frameForParentView

    @Router
    private var router

    @LazyState
    private var viewModel: ContentGroupViewModel<ItemContentGroupProvider>

    @LazyState
    private var deleteViewModel: ItemMaintenanceViewModel
    @LazyState
    private var focusCoordinator = FocusCoordinator(initial: Component.play)
    @LazyState
    private var provider: ItemContentGroupProvider

    private var buttonConfiguration = ItemActionButtons.Configuration()

    init(provider: ItemContentGroupProvider) {
        self._deleteViewModel = LazyState(wrappedValue: ItemMaintenanceViewModel(item: provider.item))
        self._provider = LazyState(wrappedValue: provider)
        self._viewModel = LazyState(wrappedValue: ContentGroupViewModel(provider: provider))
    }

    private var isCompact: Bool {
        viewLayout.usesCompactDetail
    }

    private var usesCompactEnhancedHeader: Bool {
        guard !viewLayout.isLarge,
              let navigation = frameForParentView[.navigationStack],
              navigation.frame.width > 0
        else { return isCompact }

        return viewLayout.resolving(size: navigation.sizeIncludingSafeArea).usesCompactDetail
    }

    private var isEnhanced: Bool {
        switch itemViewType {
        case .enhanced:
            guard provider.item.backdropImageTags?.isNotEmpty == true else {
                return false
            }

            if usesCompactEnhancedHeader {
                return provider.item.type == .movie
                    || provider.item.type == .series
                    || provider.item.type == .program
                    || provider.item.type == .liveTvProgram
            }

            return provider.item.type != .person && provider.item.type != .season

        case .simple:
            return false
        }
    }

    private var contentGroups: [any ContentGroup] {
        let header: any ContentGroup = switch (isEnhanced, isEnhanced ? usesCompactEnhancedHeader : isCompact) {
        case (true, true):
            CompactEnhancedHeaderContentGroup(provider: provider)
        case (true, false):
            RegularEnhancedHeaderContentGroup(provider: provider)
        case (false, true):
            CompactSimpleHeaderContentGroup(provider: provider)
        case (false, false):
            RegularSimpleHeaderContentGroup(provider: provider)
        }

        if viewModel.groups.isEmpty {
            switch viewModel.state {
            case .initial, .refreshing:
                return [header, DetailLifecycleGroup(phase: .loading, retry: viewModel.refresh)]

            case .error:
                return [header, DetailLifecycleGroup(
                    phase: .failed(viewModel.error ?? ErrorMessage(L10n.unknownError)),
                    retry: viewModel.refresh
                )]

            case .content:
                break
            }
        }
        return [header] + viewModel.groups
    }

    @ContentBuilder
    private var content: some View {
        Group {
            if isEnhanced, !viewLayout.isLarge {
                BlurredNavigationBarScrollView(groups: contentGroups)
            } else {
                ContentGroupScrollView(
                    provider: provider,
                    groups: contentGroups,
                    isEnhanced: isEnhanced
                )
            }
        }
        .onAppear { UXSignposts.poster.emitEvent("DetailSnapshotVisible") }
    }

    @ContentBuilder
    var body: some View {
        let (_, overflow, menu) = buttonConfiguration.resolvedButtons(for: provider)

        GeometryReader { proxy in
            let safeArea = frameForParentView[.navigationStack]?.safeAreaInsets ?? proxy.safeAreaInsets
            let horizontalInsets = EdgeInsets(
                top: 0,
                leading: viewLayout.isLarge ? 0 : safeArea.leading,
                bottom: 0,
                trailing: viewLayout.isLarge ? 0 : safeArea.trailing
            )

            ZStack {
                switch viewModel.state {
                case .content:
                    content

                case .error:
                    if provider.item.name != nil {
                        content
                    } else {
                        StateContainer(phase: .failed(viewModel.error ?? ErrorMessage(L10n.unknownError)), retry: viewModel.refresh) {
                            content
                        } placeholder: {
                            ScreenSkeleton()
                        }
                    }

                case .initial, .refreshing:
                    if provider.item.name != nil {
                        content
                    } else {
                        StateContainer(phase: .loading, retry: viewModel.refresh) {
                            content
                        } placeholder: {
                            ScreenSkeleton()
                        }
                    }
                }
            }
            .layoutContainer(size: CGSize(
                width: max(0, proxy.size.width - horizontalInsets.leading - horizontalInsets.trailing),
                height: proxy.size.height
            ))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(horizontalInsets)
            .frame(width: proxy.size.width, height: proxy.size.height)
            .animation(
                viewLayout.isLarge ? nil : .smooth(duration: 0.35),
                value: horizontalInsets
            )
        }
        .ignoresSafeArea(.container, edges: viewLayout.isLarge ? [] : .horizontal)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: viewModel.state)
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: viewModel.background.states)
        .toolbarTitleDisplayMode(.inline)
        .navigationTitle(provider.item.displayTitle)
        .refreshable {
            await viewModel.background.refresh()
        }
        .onFirstAppear {
            viewModel.refresh()
        }
        .environment(focusCoordinator)
        .confirmationDialog(
            L10n.deleteItemConfirmationMessage,
            isPresented: $provider.isPresentingDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button(
                L10n.confirm,
                role: .destructive,
                action: deleteViewModel.delete
            )

            Button(L10n.cancel, role: .cancel) {}
        }
        .onChange(of: provider.$item.value == nil) { _, isUnavailable in
            if isUnavailable {
                router.dismiss()
            }
        }
        .actionErrors(deleteViewModel.core.errorPublisher)
        .errorMessage($provider.actionError)
        .toolbarVisibility(.hidden, for: .navigationBar)
        .accessibilityIdentifier("itemDetail")
    }
}
