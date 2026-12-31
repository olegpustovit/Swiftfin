//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import XCTest

extension Robot {

    func signIn(to server: String, username: String) {
        // On a fresh install nothing reports focus until the first remote press.
        if !snapshotElements().contains(where: \.hasFocus) {
            sleep(2)
            XCUIRemote.shared.press(.down)
            sleep(1)
        }
        tap(button(L10n.connect))

        let field = waitFor(app.textFields[L10n.url])

        type(server, into: field)

        // Two Connect buttons can remain visible. Submit the one nearest the URL field.
        let center = CGPoint(x: field.frame.midX, y: field.frame.midY)

        func distance(_ element: XCUIElement) -> CGFloat {
            let frame = element.frame

            return hypot(frame.midX - center.x, frame.midY - center.y)
        }

        guard let connect = buttons(labeled: L10n.connect).allElementsBoundByIndex.min(by: { distance($0) < distance($1) }) else {
            XCTFail("Missing Connect button beside the server URL")
            return
        }

        tap(connect)
        tap(largest(buttons(containing: L10n.addUser)))
        type(username, into: waitFor(app.textFields[L10n.username]))

        tap(button(L10n.signIn))
    }

    @discardableResult
    func home() -> Self {
        selectTab(L10n.home)
        return self
    }

    func media() -> Self {
        selectTab(L10n.library)
        return self
    }

    /// Opens a library card from the Library tab.
    func library(_ name: String) -> Self {
        selectTab(L10n.library)
        // The Movies/Shows tabs share library names; cards are the larger buttons.
        let card = largest(buttons(labeled: name))
        tap(card)
        sleep(2)
        return self
    }

    func item(_ title: String) -> Self {
        let item = buttons(containing: title).firstMatch

        reveal(item)
        tap(item)
        return self
    }

    func switchUser() -> Self {
        selectTab(L10n.settings)

        tap(button(L10n.switchUser))
        return self
    }

    private func selectTab(_ name: String) {
        let diagnostic = app.otherElements["tabNavigationDiagnostics"]
        func isSelected() -> Bool {
            let fields = (diagnostic.value as? String ?? "").split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            return fields.count == 2 && fields[1] == name
        }

        // Nothing reports focus until the first remote press after launch.
        if !snapshotElements().contains(where: \.hasFocus) {
            XCUIRemote.shared.press(.down)
            sleep(1)
        }

        if diagnostic.exists, isSelected() {
            return
        }

        let tab = app.tabBars.buttons[name].firstMatch
        waitFor(tab)

        // The top tab bar slides off-screen while content is focused; Menu brings focus
        // back to it. Menu on the visible tab bar would leave the app, so only press while hidden.
        for _ in 0 ..< 2 where tab.frame.maxY <= 0 || tab.frame.height == 0 {
            XCUIRemote.shared.press(.menu)
            sleep(2)
        }

        // Focusing a top tab selects it.
        focus(tab)
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !diagnostic.exists || isSelected() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 10), .completed, "Tab bar did not select \(name)")
        XCUIRemote.shared.press(.down)
        sleep(1)
    }
}
