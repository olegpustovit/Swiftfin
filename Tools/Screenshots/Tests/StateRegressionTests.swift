//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import JellyfinAPI
import Observation
import XCTest

final class StateRegressionTests: XCTestCase {

    @MainActor
    func testGroupRefreshKeepsLoadedModelAndAcceptsNewPresentation() {
        let loaded = PagedGroupFixture.Model(loadedIDs: Array(1 ... 250), focusedID: 205)
        let previous = PagedGroupFixture(title: "Old library title", preferredEpisode: "episode1", viewModel: loaded)
        let fresh = PagedGroupFixture(
            title: "Renamed library",
            preferredEpisode: "episode2",
            viewModel: .init(loadedIDs: [], focusedID: nil)
        )
        let reconciled = fresh.preservingViewModel(from: previous)
        XCTAssertTrue(reconciled.viewModel === loaded)
        XCTAssertEqual(reconciled.viewModel.loadedIDs.count, 250)
        XCTAssertEqual(reconciled.viewModel.focusedID, 205)
        XCTAssertEqual(reconciled.title, "Renamed library")
        XCTAssertEqual(reconciled.preferredEpisode, "episode2")
    }

    @MainActor
    func testSharedHandleReplacementInvalidatesObservation() {
        let model = SharedHandleFixture()
        let changed = expectation(description: "Wrapped handle replacement observed")
        withObservationTracking {
            XCTAssertEqual(model.value, "first")
        } onChange: {
            changed.fulfill()
        }
        model.value = "second"
        wait(for: [changed], timeout: 1)
        XCTAssertEqual(model.value, "second")

        let projectedChanged = expectation(description: "Projected handle replacement observed")
        withObservationTracking {
            XCTAssertEqual(model.value, "second")
        } onChange: {
            projectedChanged.fulfill()
        }
        model.$value = TestSharedHandle(snapshot: "third")
        wait(for: [projectedChanged], timeout: 1)
        XCTAssertEqual(model.value, "third")
    }

    @MainActor
    func testSharedCollectionAndOptionalReplacementInvalidateObservation() {
        let model = SharedHandleFixture()
        let collectionChanged = expectation(description: "Collection replacement observed")
        let optionalChanged = expectation(description: "Optional replacement observed")
        withObservationTracking {
            XCTAssertEqual(model.values, ["first"])
        } onChange: { collectionChanged.fulfill() }
        withObservationTracking {
            XCTAssertNil(model.optional)
        } onChange: { optionalChanged.fulfill() }
        model.values = ["second", "third"]
        model.optional = "available"
        wait(for: [collectionChanged, optionalChanged], timeout: 1)
        XCTAssertEqual(model.values, ["second", "third"])
        XCTAssertEqual(model.optional, "available")
    }

    func testUpNextCountdownPausesCancelsAndResetsForAnotherEpisode() {
        var countdown = UpNextCountdown()
        for second in 0 ... 5 {
            XCTAssertFalse(countdown.update(itemID: "episode1", eligible: true, playing: true, now: Double(second)))
        }
        XCTAssertEqual(countdown.remaining, 5)
        XCTAssertFalse(countdown.update(itemID: "episode1", eligible: true, playing: false, now: 30))
        XCTAssertFalse(countdown.update(itemID: "episode1", eligible: true, playing: true, now: 60))
        XCTAssertEqual(countdown.remaining, 5)
        countdown.cancel()
        XCTAssertFalse(countdown.update(itemID: "episode1", eligible: true, playing: true, now: 61))
        XCTAssertFalse(countdown.update(itemID: "episode2", eligible: true, playing: true, now: 62))
        XCTAssertEqual(countdown.remaining, 10)
        XCTAssertFalse(countdown.isCancelled)
        for second in 63 ..< 72 {
            XCTAssertFalse(countdown.update(itemID: "episode2", eligible: true, playing: true, now: Double(second)))
        }
        XCTAssertTrue(countdown.update(itemID: "episode2", eligible: true, playing: true, now: 72))
        XCTAssertFalse(countdown.update(itemID: "episode2", eligible: false, playing: true, now: 73))
        XCTAssertEqual(countdown.remaining, 10)
    }

    func testTypedDeepLinksKeepTheirDestination() throws {
        let play = try XCTUnwrap(try DeepLink(XCTUnwrap(URL(string: "swiftfinx://play/episode-1?server=server-1&user=user-1"))))
        XCTAssertEqual(play.destination, .play(id: "episode-1"))
        XCTAssertEqual(play.serverID, "server-1")
        XCTAssertEqual(play.userID, "user-1")
        XCTAssertEqual(
            try DeepLink(XCTUnwrap(URL(string: "swiftfin://server-1/user-1/library/movies")))?.destination,
            .library(id: "movies")
        )
        XCTAssertEqual(try DeepLink(XCTUnwrap(URL(string: "jellyfin://server-1/user-1/item/movie")))?.destination, .item(id: "movie"))
    }

    func testDeepLinksRejectMalformedAndAmbiguousDestinations() throws {
        for value in [
            "https://play/item?server=s&user=u",
            "swiftfinx://play/item?server=s",
            "swiftfinx://play/item?server=s&user=u&user=v",
            "swiftfinx://play/a/b?server=s&user=u",
            "swiftfinx://play/item?server=s&user=u#fragment",
            "swiftfinx://s/u/unknown/item",
        ] {
            XCTAssertNil(try DeepLink(XCTUnwrap(URL(string: value))), value)
        }
    }

    func testRefreshCoversEveryLoadedPage() {
        let window = LibraryRefreshWindow(offset: 250, visibleCount: 250)
        XCTAssertTrue(window.needsAnotherPage(nextOffset: 50, visibleCount: 50, hasMore: true))
        XCTAssertTrue(window.needsAnotherPage(nextOffset: 200, visibleCount: 200, hasMore: true))
        XCTAssertFalse(window.needsAnotherPage(nextOffset: 250, visibleCount: 250, hasMore: true))
    }

    func testRefreshContinuesPastDuplicateAndFilteredRows() {
        let window = LibraryRefreshWindow(offset: 250, visibleCount: 200)
        XCTAssertTrue(window.needsAnotherPage(nextOffset: 250, visibleCount: 180, hasMore: true))
        XCTAssertTrue(window.needsAnotherPage(nextOffset: 200, visibleCount: 200, hasMore: true))
        XCTAssertFalse(window.needsAnotherPage(nextOffset: 300, visibleCount: 200, hasMore: true))
        XCTAssertFalse(window.needsAnotherPage(nextOffset: 200, visibleCount: 180, hasMore: false))
    }

    func testStopPublishesResumePositionWithoutSocket() {
        let item = BaseItemDto(id: "movie", userData: UserItemDataDto(isFavorite: true, key: "movie"))
        let data = PlaybackProgressSnapshot.userData(item: item, positionTicks: 400, durationTicks: 1000, reachedCredits: false)
        XCTAssertEqual(data.itemID, "movie")
        XCTAssertEqual(data.playbackPositionTicks, 400)
        XCTAssertEqual(data.playedPercentage, 40)
        XCTAssertEqual(data.isPlayed, false)
        XCTAssertEqual(data.isFavorite, true)
    }

    func testCreditsAndNaturalCompletionClearResumePosition() {
        let item = BaseItemDto(id: "episode")
        let credits = PlaybackProgressSnapshot.userData(item: item, positionTicks: 900, durationTicks: 1000, reachedCredits: true)
        let ended = PlaybackProgressSnapshot.userData(item: item, positionTicks: 1000, durationTicks: 1000, reachedCredits: false)
        for data in [credits, ended] {
            XCTAssertEqual(data.playbackPositionTicks, 0)
            XCTAssertEqual(data.isPlayed, true)
            XCTAssertEqual(data.playedPercentage, 100)
        }
    }

    func testStopBoundsInvalidPositionsAndUnknownDuration() {
        let item = BaseItemDto(id: "item")
        XCTAssertEqual(
            PlaybackProgressSnapshot.userData(item: item, positionTicks: -100, durationTicks: 1000, reachedCredits: false)
                .playbackPositionTicks,
            0
        )
        let unknown = PlaybackProgressSnapshot.userData(item: item, positionTicks: 200, durationTicks: nil, reachedCredits: false)
        XCTAssertEqual(unknown.playbackPositionTicks, 200)
        XCTAssertEqual(unknown.isPlayed, false)
        XCTAssertNil(unknown.playedPercentage)
    }
}

@MainActor
private struct PagedGroupFixture: GroupModelRetention {

    final class Model {

        let loadedIDs: [Int]
        let focusedID: Int?
        init(loadedIDs: [Int], focusedID: Int?) {
            self.loadedIDs = loadedIDs
            self.focusedID = focusedID
        }
    }

    let title: String
    let preferredEpisode: String
    var viewModel: Model
}

@MainActor
private struct TestSharedHandle: SharedHandle {

    let snapshot: String
    var value: String? {
        snapshot
    }

    static func resolve(_ value: String) -> Self {
        .init(snapshot: value)
    }
}

@MainActor
@Observable
private final class SharedHandleFixture {

    @ObservationIgnored
    @SharedElement<TestSharedHandle>
    var value = "first"
    @ObservationIgnored
    @OptionalSharedElement<TestSharedHandle>
    var optional: String? = nil
    @ObservationIgnored
    @SharedCollection<TestSharedHandle>
    var values = ["first"]
}
