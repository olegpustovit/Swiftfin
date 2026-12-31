//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Combine
import Defaults
import Get
import JellyfinAPI
import SwiftUI

@Observable
final class ItemContentGroupProvider: ViewModel, ContentGroupProvider {

    @ObservationIgnored

    @SharedBaseItem
    private(set) var item: BaseItemDto
    @ObservationIgnored
    @SharedBaseItems
    private(set) var localTrailers: [BaseItemDto] = []
    @ObservationIgnored
    @OptionalSharedBaseItem
    private(set) var randomBackdropItem: BaseItemDto?

    var isPresentingDeleteConfirmation = false

    private(set) var playbackIntent: PlaybackIntent?

    let id: String

    var displayTitle: String {
        item.displayTitle
    }

    var refreshRequests: AnyPublisher<ContentGroupRefreshRequest, Never> {
        guard let store = userSession?.items else {
            return Combine.Empty().eraseToAnyPublisher()
        }

        return store.changes
            .compactMap { [weak self, weak store] change -> ContentGroupRefreshRequest? in
                guard let self, case let .updated(update) = change else { return nil }

                if update.itemID == self.id, update.metadataChanged {
                    return ContentGroupRefreshRequest()
                }

                // Series and season playback selection depends on their children's progress
                guard self.item.type == .series || self.item.type == .season,
                      update.userDataChanged else { return nil }

                let changedItem = store?[update.itemID]?.value

                if update.itemID == self.id || changedItem?.seriesID == self.id || changedItem?.seasonID == self.id ||
                    changedItem?.type == nil {
                    return ContentGroupRefreshRequest()
                }

                return nil
            }
            .eraseToAnyPublisher()
    }

    init(item: BaseItemDto) {
        self.id = item.id ?? "Unknown"
        self.item = item
        super.init()
        self.playbackIntent = item.isPlayable ? item.getPlaybackIntent(userSession: userSession) : nil
    }

    init(id: String) {
        self.id = id
        self.item = .init(id: id)
        super.init()
    }

    func makeGroups(environment: Empty) async throws -> [any ContentGroup] {
        let userSession = try requireUserSession()
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-delayItemEnrichment"),
           arguments.indices.contains(index + 1),
           let delay = Double(arguments[index + 1]),
           delay > 0 {
            try await Task.sleep(for: .seconds(min(delay, 30)))
        }
        #endif
        let entry = try await userSession.getFullItem(item)
        let fullItem = entry.snapshot

        async let newPlaybackIntent = resolvePlaybackIntent(
            for: fullItem,
            userSession: userSession
        )

        async let newLocalTrailers = try? localTrailers(for: fullItem)
        async let newRandomBackdropItem = try? randomBackdropItem(for: fullItem)

        guard $item.value != nil, let fullItem = entry.value else { throw ItemStore.StoreError.itemUnavailable }

        $item = entry
        playbackIntent = try await newPlaybackIntent
        localTrailers = await newLocalTrailers ?? []
        randomBackdropItem = await newRandomBackdropItem

        return try await _makeGroups(
            item: fullItem,
            itemID: id
        )
    }

    @ContentGroupBuilder
    private func _makeGroups(item: BaseItemDto, itemID: String) async throws -> [any ContentGroup] {
        switch item.type {
        case .season, .series:
            SeriesEpisodeContentGroup(parent: item, playButtonItem: playbackIntent?.item)

        case .episode:
            if let seriesID = item.seriesID {
                SeriesEpisodeContentGroup(
                    parent: BaseItemDto(id: seriesID, name: item.seriesName, type: .series),
                    playButtonItem: item
                )
            }

        default:
            []
        }

        if let people = item.mergedPeople, people.isNotEmpty {
            PosterGroup(
                id: "cast-and-crew",
                library: StaticLibrary(title: L10n.castAndCrew.localizedCapitalized, id: "cast-and-crew", elements: people),
                posterDisplayType: .square,
                posterSize: .small
            )
        }

        if Defaults[.Customization.shouldShowRecommendations] {
            PosterGroup(
                id: "similar-items",
                library: SimilarItemsLibrary(itemID: itemID, itemType: item.type),
                posterDisplayType: .portrait
            )
        }

        if item.type == .movie, item.partCount ?? 0 > 1 {
            PosterGroup(id: "additional-parts", library: AdditionalPartsLibrary(itemID: itemID), posterDisplayType: .landscape)
        }

        PosterGroup(id: "special-features", library: SpecialFeaturesLibrary(itemID: itemID), posterDisplayType: .landscape)

        switch item.type {
        case .boxSet, .person, .musicArtist:
            try await ItemTypeContentGroupProvider(
                itemTypes: BaseItemKind.supportedCases.appending(.episode).appending(.person),
                parent: item
            ).makeGroups(environment: .default)

        case .channel, .liveTvChannel, .tvChannel:
            PosterGroup(id: "channel-programs", library: ChannelScheduleLibrary(channel: item), posterDisplayType: .landscape)

        default:
            []
        }

        ItemInformationGroup(id: "item.information", item: item)
        AboutItemGroup(displayTitle: L10n.about, id: "about", item: item)
    }

    var actionError: Error?

    func toggleIsFavorite() async {
        do {
            let session = try requireUserSession()
            try await session.setFavorite($item, to: item.userData?.isFavorite != true)
        } catch {
            actionError = error
        }
    }

    func toggleIsPlayed() async {
        do {
            let session = try requireUserSession()
            try await session.setPlayed($item, to: item.userData?.isPlayed != true)
        } catch {
            actionError = error
        }
    }

    enum PlaybackSelection {

        case mediaSource(MediaSourceInfo?)
        case audioStreamIndex(Int?)
        case subtitleStreamIndex(Int?)
        case bitrate(PlaybackBitrate)
    }

    func select(_ selection: PlaybackSelection) {
        guard var intent = playbackIntent else { return }

        switch selection {
        case let .mediaSource(source):
            intent.configuration.selectMediaSource(id: source?.id)
        case let .audioStreamIndex(index):
            intent.configuration.selectTracks(audio: index ?? -1)
        case let .subtitleStreamIndex(index):
            intent.configuration.selectTracks(subtitle: index ?? -1)
        case let .bitrate(bitrate):
            intent.configuration.requestedBitrate = bitrate
        }

        playbackIntent = intent
    }

    func resolvePlaybackIntent(
        for item: BaseItemDto,
        userSession: UserSession
    ) async throws -> PlaybackIntent? {
        let playbackItem: BaseItemDto? = switch item.type {
        case .series:
            if let resumeItem = try await resumeItem(for: item) {
                resumeItem
            } else if let nextUp = try await nextUpItem(for: item) {
                nextUp
            } else {
                try await firstAvailableItem(for: item)
            }

        case .season:
            if let resumeItem = try await resumeItem(for: item) {
                resumeItem
            } else {
                if let unplayed = try await firstAvailableItem(for: item, played: false) {
                    unplayed
                } else {
                    try await firstAvailableItem(for: item)
                }
            }

        default:
            item.isPlayable ? item : nil
        }

        guard let playbackItem else { return nil }

        if item.type == .series || item.type == .season {
            let entry = try await userSession.getFullItem(playbackItem)

            // Keep the record alive until the playback intent takes ownership
            return withExtendedLifetime(entry) {
                entry.snapshot.getPlaybackIntent(userSession: userSession)
            }
        }

        return playbackItem.getPlaybackIntent(userSession: userSession)
    }

    private func nextUpItem(for item: BaseItemDto) async throws -> BaseItemDto? {
        var parameters = Paths.GetNextUpParameters()
        parameters.seriesID = item.id
        parameters.userID = try authenticatedUser.id
        parameters.limit = 1
        parameters.enableUserData = true

        let request = Paths.getNextUp(parameters: parameters)
        let response = try await send(request)

        guard let item = response.value.items?.first, !item.isMissing else {
            return nil
        }

        return item
    }

    private func resumeItem(for item: BaseItemDto) async throws -> BaseItemDto? {
        var parameters = Paths.GetResumeItemsParameters()
        parameters.limit = 1
        parameters.parentID = item.id
        parameters.userID = try authenticatedUser.id
        parameters.enableUserData = true

        let request = Paths.getResumeItems(parameters: parameters)
        let response = try await send(request)

        return response.value.items?.first(where: { !$0.isMissing })
    }

    private func firstAvailableItem(for item: BaseItemDto, played: Bool? = nil) async throws -> BaseItemDto? {
        var parameters = Paths.GetItemsParameters()
        parameters.includeItemTypes = [.episode]
        parameters.isMissing = false
        parameters.isPlayed = played
        parameters.isRecursive = true
        parameters.limit = 1
        parameters.parentID = item.id
        parameters.sortOrder = [.ascending]

        let request = Paths.getItems(parameters: parameters)
        let response = try await send(request)

        return response.value.items?.first
    }

    private func localTrailers(for item: BaseItemDto) async throws -> [BaseItemDto] {
        guard let itemID = item.id else { return [] }

        let request = try Paths.getLocalTrailers(itemID: itemID, userID: authenticatedUser.id)
        let response = try await send(request)

        return response.value
    }

    private func randomBackdropItem(for item: BaseItemDto) async throws -> BaseItemDto? {
        guard item.type == .person || item.type == .musicArtist || item.type == .boxSet else {
            return nil
        }

        var parameters = Paths.GetItemsParameters()
        parameters.includeItemTypes = [.movie, .series]
        parameters.isRecursive = true
        parameters.limit = 1
        parameters.sortBy = [.random]
        parameters.userID = try authenticatedUser.id

        switch item.libraryType {
        case .boxSet, .collectionFolder, .userView:
            parameters.parentID = item.id
        case .person:
            parameters.personIDs = item.id.map { [$0] }
        default:
            parameters.parentID = item.id
        }

        let request = Paths.getItems(parameters: parameters)
        let response = try await send(request)

        return response.value.items?.first
    }
}
