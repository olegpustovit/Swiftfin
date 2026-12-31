//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import XCTest

/// Runs against the isolated library made by prepare-paging-fixtures.py.
final class PagingUXTests: XCTestCase {

    @MainActor
    func testLoadedPagesAndFocusedPosterSurviveForegroundRefresh() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-libraryDiagnostics", "-navigationDiagnostics"]
        app.launch()
        let robot = Robot(app: app)
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            robot.button(L10n.home).exists || robot.button(L10n.connect).exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed)
        if robot.button(L10n.connect).exists {
            robot.signIn(to: "http://localhost:8096", username: "demo")
        }
        robot.library("Paging Fixtures")
        let first = robot.buttons(containing: "Paging Fixture 0001").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        robot.focus(first)

        func focusedIndex() -> Int {
            guard let suffix = robot.focusedLabel?.components(separatedBy: "Paging Fixture ").last else { return 0 }

            return Int(suffix.prefix(4)) ?? 0
        }
        for _ in 0 ..< 100 {
            if focusedIndex() >= 200 {
                break
            }
            XCUIRemote.shared.press(.down)
        }
        XCTAssertGreaterThanOrEqual(focusedIndex(), 200, "Must scroll past four production pages")
        let focusedLabel = try XCTUnwrap(robot.focusedLabel)
        let diagnostic = app.otherElements["libraryDiagnostics"]
        XCTAssertTrue(diagnostic.exists)
        func snapshot() -> (count: Int, refreshed: Double) {
            let fields = (diagnostic.value as? String ?? "").split(separator: "|")
            guard fields.count == 2 else { return (0, 0) }

            return (Int(fields[0]) ?? 0, Double(fields[1]) ?? 0)
        }
        let before = snapshot()
        XCTAssertGreaterThanOrEqual(before.count, 200)

        // The real foreground notification invalidates the session store; no test
        // hook invokes the paging model or replaces its collection.
        XCUIRemote.shared.press(.home)
        let backgrounded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            app.state == .runningBackground || app.state == .runningBackgroundSuspended
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [backgrounded], timeout: 10), .completed)
        app.activate()
        let refreshed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            snapshot().refreshed > before.refreshed
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [refreshed], timeout: 30), .completed)
        XCTAssertGreaterThanOrEqual(snapshot().count, before.count, "Refresh must retain every loaded page")
        XCTAssertEqual(robot.focusedLabel, focusedLabel, "Refresh must retain the focused poster and scroll position")
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Focused poster after loaded-window refresh"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
