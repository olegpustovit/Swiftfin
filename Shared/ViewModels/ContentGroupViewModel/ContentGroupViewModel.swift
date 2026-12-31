//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Combine
import Foundation
import Observation

@Observable
@StatefulObservable
final class ContentGroupViewModel<Provider: ContentGroupProvider>: ViewModel {

    @CasePathable
    enum Action {

        case refresh

        var transition: Transition {
            .to(.refreshing, then: .content)
                .whenBackground(.refreshing)
        }
    }

    enum BackgroundState {

        case refreshing
    }

    enum State {

        case content
        case error
        case initial
        case refreshing
    }

    @ObservationIgnored
    private var isRefreshingGroups = false
    @ObservationIgnored
    private var needsGroupRebuild = true

    private let refreshSource = UUID()

    private var candidateGroups: [any ContentGroup] = []
    var provider: Provider

    var groups: [any ContentGroup] {
        candidateGroups.filter(\._shouldBeResolved)
    }

    init(provider: Provider) {
        self.provider = provider
        super.init()

        provider.refreshRequests
            .filter { [refreshSource] in $0.source != refreshSource }
            .handleEvents(receiveOutput: { [weak self] _ in self?.needsGroupRebuild = true })
            .debounce(for: .milliseconds(350), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.state == .content else { return }

                self.refreshIfPendingChanges()
            }
            .store(in: &cancellables)
    }

    func refreshIfNeeded(
        sinceLastDisappear interval: TimeInterval,
        staleThreshold: TimeInterval = 60
    ) {
        guard interval > staleThreshold || needsGroupRebuild else { return }

        background.refresh()
    }

    func refreshIfPendingChanges() {
        guard needsGroupRebuild, !isRefreshingGroups else { return }

        background.refresh()
    }

    @Function(\Action.Cases.refresh)
    private func _refresh() async throws {
        if !StateTask.isBackground {
            needsGroupRebuild = true
        }

        guard !isRefreshingGroups else { return }

        let rebuildGroups = needsGroupRebuild
        needsGroupRebuild = false

        do {
            isRefreshingGroups = true
            defer { isRefreshingGroups = false }

            try await ContentGroupRefreshRequest.$currentSource.withValue(refreshSource) {
                if rebuildGroups {
                    try await fullRefresh()
                } else {
                    await refreshViewModels(in: candidateGroups, inBackground: true)
                    try Task.checkCancellation()
                }
            }
        } catch {
            needsGroupRebuild = needsGroupRebuild || rebuildGroups
            throw error
        }

        refreshIfPendingChanges()
    }

    private func uniqueViewModels(in groups: [any ContentGroup]) -> [any WithRefresh] {
        var seen = Set<ObjectIdentifier>()
        return groups.map { $0.viewModel as any WithRefresh }
            .filter { seen.insert(ObjectIdentifier($0 as AnyObject)).inserted }
    }

    private func refreshViewModels(in groups: [any ContentGroup], inBackground: Bool) async {
        await withTaskGroup(of: Void.self) { group in
            for viewModel in uniqueViewModels(in: groups) {
                group.addTask {
                    if inBackground {
                        await viewModel.background.refresh()
                    } else {
                        await viewModel.refresh()
                    }
                }
            }
        }
    }

    private func fullRefresh() async throws {
        let interval = UXSignposts.poster.beginInterval("ContentGroups", id: UXSignposts.poster.makeSignpostID())
        defer { UXSignposts.poster.endInterval("ContentGroups", interval) }
        let newGroups = try await provider.makeGroups(environment: provider.environment)
        try Task.checkCancellation()

        // A deterministic group ID also owns its model and loaded pagination.
        // Recreating a row model would discard pages even if SwiftUI kept its view.
        let previous = Dictionary(candidateGroups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let retained = newGroups.compactMap { group in
            previous[group.id].map { group.preservingViewModel(from: $0) }
        }
        let inserted = newGroups.filter { previous[$0.id] == nil }
        candidateGroups = newGroups.map { group in
            previous[group.id].map { group.preservingViewModel(from: $0) } ?? group
        }

        // Publish every row first; each model independently resolves content or retry.
        async let refreshRetained: Void = refreshViewModels(in: retained, inBackground: true)
        async let refreshInserted: Void = refreshViewModels(in: inserted, inBackground: false)
        _ = await (refreshRetained, refreshInserted)
        try Task.checkCancellation()
    }
}
