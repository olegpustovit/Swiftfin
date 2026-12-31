//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import XCTest

final class AppUXTests: XCTestCase {

    private var server: Server!
    private var movie: Server.Fixture!
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        let environment = ProcessInfo.processInfo.environment
        server = try await Server.connect(
            url: environment["JF_SERVER"] ?? "http://localhost:8096",
            username: environment["JF_ADMIN_USER"] ?? "tester",
            password: environment["JF_ADMIN_PASSWORD"] ?? "tester"
        )
        try await server.resetFixtures()
        movie = try await server.fixture(fileName: "Test Movie (2024).mkv")
    }

    @MainActor
    private func launch(_ arguments: [String] = []) -> Robot {
        app = XCUIApplication()
        app
            .launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-playbackDiagnostics", "-navigationDiagnostics"] +
            arguments
        app.launch()
        let robot = Robot(app: app)
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in
            robot.button(L10n.home).exists || robot.button(L10n.connect).exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed)
        if robot.button(L10n.connect).exists {
            robot.signIn(to: server.url, username: ProcessInfo.processInfo.environment["JF_USER"] ?? "demo")
        }
        robot.home()
        return robot
    }

    @MainActor
    func testColdAndWarmDeepLinksRouteThroughHome() async throws {
        let robot = launch()
        robot.library("Movies")
        let itemURL = try await server.deepLink(kind: "item", itemID: movie.id)
        app.terminate()
        app.open(itemURL)
        let detail = app.descendants(matching: .any)["itemDetail"].firstMatch
        let foundDetail = detail.waitForExistence(timeout: 20)
        if !foundDetail {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCTAssertTrue(foundDetail, app.debugDescription)
        XCTAssertTrue(detail.staticTexts[movie.name].firstMatch.exists)
        XCTAssertEqual(app.otherElements["tabNavigationDiagnostics"].value as? String, "default-content-group-provider|Home")

        robot.library("Movies")
        let playURL = try await server.deepLink(kind: "play", itemID: movie.id)
        XCUIDevice.shared.system.open(playURL)
        _ = try await server.waitForSession(id: movie.id) { $0.positionSeconds > 1 && !$0.isPaused }
        XCTAssertEqual(app.otherElements["tabNavigationDiagnostics"].value as? String, "default-content-group-provider|Home")
        for _ in 0 ..< 3 {
            XCUIRemote.shared.press(.menu)
            try await Task.sleep(for: .seconds(1))
            if !app.otherElements["nativePlaybackDiagnostics"].exists {
                break
            }
        }
        try await server.waitForNoSession(id: movie.id)

        let libraryID = try await server.movieLibraryID()
        let libraryURL = try await server.deepLink(kind: "library", itemID: libraryID)
        XCUIDevice.shared.system.open(libraryURL)
        XCTAssertTrue(app.descendants(matching: .any)["librarySort"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(app.otherElements["tabNavigationDiagnostics"].value as? String, "default-content-group-provider|Home")

        XCUIDevice.shared.system.open(itemURL)
        XCTAssertTrue(detail.waitForExistence(timeout: 20))
        XCTAssertTrue(detail.staticTexts[movie.name].firstMatch.exists)

        app.terminate()
        app.open(playURL)
        _ = try await server.waitForSession(id: movie.id) { $0.positionSeconds > 1 && !$0.isPaused }
        XCTAssertEqual(app.otherElements["tabNavigationDiagnostics"].value as? String, "default-content-group-provider|Home")
        for _ in 0 ..< 3 {
            XCUIRemote.shared.press(.menu)
            try await Task.sleep(for: .seconds(1))
            if !app.otherElements["nativePlaybackDiagnostics"].exists {
                break
            }
        }
        try await server.waitForNoSession(id: movie.id)
    }

    @MainActor
    func testHomeHasActionsAndMovesDirectlyIntoUpNext() async throws {
        try await server.setResumePosition(itemID: movie.id, seconds: 45)
        let robot = launch()
        let play = app.buttons["heroPlay"]
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["heroMoreInfo"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["upNext"].firstMatch.exists)
        XCTAssertFalse(robot.buttons(labeled: L10n.nextUp).firstMatch.exists, "Row headings must not take focus")
        robot.focus(play)
        XCUIRemote.shared.press(.down)
        let rowFocus = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            robot.focusedLabel?.contains(self.movie.name) == true
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [rowFocus], timeout: 5), .completed, "One Down press must reach an Up Next card")
        XCTAssertEqual(app.activityIndicators.count, 0)
    }

    @MainActor
    func testDetailShowsSnapshotAndStartOverBeforeEnrichment() async throws {
        try await server.setResumePosition(itemID: movie.id, seconds: 45)
        let robot = launch(["-delayItemEnrichment", "8"])
        robot.library("Movies").item(movie.name)
        let detail = app.descendants(matching: .any)["itemDetail"].firstMatch
        let title = detail.staticTexts[movie.name].firstMatch
        let header = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            title.exists && title.isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [header], timeout: 3), .completed, "Snapshot header must appear while enrichment is delayed")
        XCTAssertTrue(detail.descendants(matching: .any)["startOver"].firstMatch.exists)
        XCTAssertEqual(app.activityIndicators.count, 0)
    }

    @MainActor
    func testSettingsSwitchesSavedProfileWithoutSigningOut() async throws {
        let userID = try await server.playbackUserID()
        let robot = launch()
        _ = robot.switchUser()
        let profile = app.buttons["profile.\(userID)"]
        XCTAssertTrue(profile.waitForExistence(timeout: 10))
        robot.tap(profile)
        XCTAssertTrue(robot.button(L10n.home).waitForExistence(timeout: 15))
        XCTAssertFalse(robot.button(L10n.connect).exists)
    }

    @MainActor
    func testLibraryControlsCanReceiveFocus() {
        let robot = launch()
        robot.library("Movies")
        for identifier in ["librarySort", "libraryFilter", "libraryLayout", "libraryShuffle"] {
            let control = app.descendants(matching: .any)[identifier].firstMatch
            XCTAssertTrue(control.waitForExistence(timeout: 10), identifier)
            robot.focus(control)
            XCTAssertEqual(robot.focusedLabel, control.label, identifier)
        }
    }

    @MainActor
    func testUpNextReconcilesAfterPlaybackWithSocketDisabled() async throws {
        let first = try await server.fixture(fileName: "Test Show S01E01.mkv")
        let second = try await server.fixture(fileName: "Test Show S01E02.mkv")
        try await server.setResumePosition(itemID: first.id, seconds: 171)
        let robot = launch(["-disableServerSocket"])
        robot.tap(app.buttons["heroPlay"])
        _ = try await server.waitForSession(id: first.id) { $0.positionSeconds > 160 }
        _ = try await server.waitForSession(id: second.id, timeout: 40) { $0.positionSeconds > 1 && !$0.isPaused }

        for _ in 0 ..< 3 {
            XCUIRemote.shared.press(.menu)
            try await Task.sleep(for: .seconds(1))
            if !app.otherElements["nativePlaybackDiagnostics"].exists {
                break
            }
        }
        try await server.waitForNoSession(id: second.id)
        let row = app.descendants(matching: .any)["upNext"].firstMatch
        let next = row.descendants(matching: .any)
            .matching(NSPredicate(
                format: "label CONTAINS %@ AND elementType IN %@",
                second.name,
                [XCUIElement.ElementType.button, .popUpButton].map(\.rawValue)
            ))
            .firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 3), "Up Next must reconcile without a socket message")
    }
}
