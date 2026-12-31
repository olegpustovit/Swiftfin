//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import JellyfinAPI

struct ResumeItemsLibrary: BaseItemKindLibrary {

    let mediaTypes: [MediaType]
    let includesNextEpisodes: Bool
    let defersRefreshDuringPlayback = true
    let parent: TitledLibraryParent = .init(displayTitle: L10n.continue, id: "continue-watching")

    var hasNextPage: Bool {
        !includesNextEpisodes
    }

    var libraryItemTypes: [BaseItemKind] {
        mediaTypes.flatMap(\.supportedLibraryItemTypes)
    }

    init(mediaTypes: [MediaType] = [.video], includesNextEpisodes: Bool = false) {
        self.mediaTypes = mediaTypes
        self.includesNextEpisodes = includesNextEpisodes
    }

    func shouldRefreshForUserDataChange(environment: Empty) -> Bool {
        true
    }

    func elementsAfterPlaybackStop(_ elements: [ItemEntry], itemID: String, next: ItemEntry?) -> [ItemEntry] {
        let index = elements.firstIndex { $0.itemID == itemID } ?? 0
        var result = elements.filter {
            includes($0, environment: .init()) && ($0.itemID != itemID || ($0.snapshot.userData?.playbackPositionTicks ?? 0) > 0)
        }
        if includesNextEpisodes,
           let next,
           !result
            .contains(where: { $0.itemID == next.itemID || ($0.snapshot.seriesID != nil && $0.snapshot.seriesID == next.snapshot.seriesID)
            }) {
            result.insert(next, at: min(index, result.count))
        }
        return result
    }

    func retrievePage(
        environment: Empty,
        pageState: LibraryPageState
    ) async throws -> [ItemPatch] {
        var parameters = Paths.GetResumeItemsParameters()
        parameters.enableUserData = true
        parameters.fields = PosterSubtitleField.itemFields
        parameters.limit = pageState.pageSize
        parameters.mediaTypes = mediaTypes
        parameters.startIndex = pageState.pageOffset
        parameters.userID = pageState.userSession.user.id

        let request = Paths.getResumeItems(parameters: parameters)
        let client = pageState.userSession.client
        guard includesNextEpisodes else {
            return try await pageState.items(from: client.send(request))
        }
        guard pageState.pageOffset == 0 else { return [] }

        // Merge the two Jellyfin feeds into one home carousel. A resumable episode
        // wins over a fresh Next Up episode from the same show.
        let next = Paths.getNextUp(parameters: .init(
            userID: pageState.userSession.user.id,
            limit: pageState.pageSize,
            fields: PosterSubtitleField.itemFields,
            enableUserData: true,
            enableResumable: false
        ))
        async let resumeResponse = client.send(request)
        async let nextResponse = try? client.send(next)
        let resumed = try await resumeResponse.patches()
        let upcoming = try await nextResponse?.patches() ?? []
        return Array(ContinueWatchingSelection.merge(resumed: resumed, upcoming: upcoming, item: \.value).prefix(pageState.pageSize))
    }

    func includes(_ element: ItemEntry, environment: Empty) -> Bool {
        guard !StoredValues[.User.hiddenUpNextIDs].contains(element.snapshot.seriesID ?? element.itemID) else { return false }

        return includesNextEpisodes || element.item.confirmedUserData?.matches([.isResumable]) != false
    }
}

private extension MediaType {

    var supportedLibraryItemTypes: [BaseItemKind] {
        switch self {
        case .audio:
            [.audio, .musicAlbum]
        case .video:
            [.episode, .movie, .video]
        case .book:
            [.book]
        case .photo:
            [.photo]
        case .unknown:
            []
        }
    }
}
