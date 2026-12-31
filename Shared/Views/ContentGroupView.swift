//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Defaults
import FactoryKit
import Foundation
import JellyfinAPI
import SwiftUI

struct ContentGroupView<Provider: ContentGroupProvider>: View {

    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion

    private enum Focus: String {

        case content = "contentGroup-content"
    }

    @Environment(\.frameForParentView)
    private var frameForParentView

    @AdaptiveLayout
    private var viewLayout

    @Router
    private var router

    @State
    private var contentGroupOptions: ContentGroupParentOption = .init()
    @LazyState
    private var viewModel: ContentGroupViewModel<Provider>

    @LazyState
    private var focusCoordinator = FocusCoordinator(waitingFor: Focus.content.rawValue, focusPlaceholder: true)

    @TabItemSelected
    private var tabItemSelected

    init(provider: Provider) {
        _viewModel = LazyState(wrappedValue: ContentGroupViewModel(provider: provider))
    }

    @ContentBuilder
    private var contentView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear
                        .frame(height: 0)
                        .id("top")

                    ContentGroupVStack(groups: viewModel.groups)
                        .edgePadding(viewLayout.isLarge && !contentGroupOptions.contains(.ignoreSafeAreaTop) ? .vertical : .bottom)
                        .padding(
                            .top,
                            contentGroupOptions.contains(.ignoreSafeAreaTop) ? 0 : (frameForParentView[.tabView]?.safeAreaInsets.top ?? 0)
                        )
                        .onPreferenceChange(ContentGroupCustomizationKey.self) { value in
                            contentGroupOptions = value
                        }
                }
            }
            .trackingFrame(for: .scrollView)
            .coordinatedFocus(Focus.content.rawValue)
            .ignoresSafeArea(
                .container,
                edges: viewLayout
                    .scrollContentEdges(extendsTop: viewLayout.isLarge || contentGroupOptions.contains(.ignoreSafeAreaTop))
            )
            .scrollIndicators(.hidden)
            .refreshable {
                await viewModel.background.refresh()
            }
            .onReceive(tabItemSelected) { event in
                if event.isRepeat, event.isRoot {
                    withAnimation {
                        proxy.scrollTo("top", anchor: .top)
                    }
                }
            }
        }
    }

    private var phase: ViewPhase {
        if viewModel.groups.isNotEmpty {
            return .content
        }
        switch viewModel.state {
        case .initial, .refreshing: return .loading
        case .content: return .empty
        case .error: return .failed(viewModel.error ?? ErrorMessage(L10n.unknownError))
        }
    }

    @ContentBuilder
    private var groupContent: some View {
        StateContainer(phase: phase, retry: viewModel.refresh) {
            contentView
        } placeholder: {
            ScreenSkeleton()
        }
    }

    @ContentBuilder
    var body: some View {
        groupContent
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: viewModel.state)
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: viewModel.background.states)
            .navigationTitle(viewModel.provider.displayTitle)
            .toolbar(router.isRootOfPath ? .hidden : .automatic, for: .navigationBar)
            .onFirstAppear {
                viewModel.refresh()
            }
            .refreshable {
                viewModel.refresh()
            }
            .sinceLastDisappear { interval in
                viewModel.refreshIfNeeded(sinceLastDisappear: interval)
            }
            .onSceneWillEnterForeground {
                viewModel.refreshIfPendingChanges()
            }
            .environment(focusCoordinator)
    }
}
