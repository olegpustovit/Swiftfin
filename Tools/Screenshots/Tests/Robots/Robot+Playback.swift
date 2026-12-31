//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import XCTest

extension Robot {

    func play() -> Self {
        let play = waitFor(app.descendants(matching: .any)["detailPlay"].firstMatch)
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == YES AND hittable == YES"), object: play)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed, "Play must be enabled and visible")
        focus(play)

        // Playback can stall on its first load, so back out and start it again.
        for _ in 0 ..< 3 {
            XCUIRemote.shared.press(.select)

            if waitForPlayback() {
                break
            }

            XCUIRemote.shared.press(.menu)
            sleep(3)

            if focusedLabel != L10n.play {
                XCUIRemote.shared.press(.menu)
                sleep(3)
            }
        }

        return self
    }

    func preparePlayback(at progress: Double) -> Self {
        waitForControlsToHide()

        for _ in 0 ..< 200 {
            XCUIRemote.shared.press(.right)
            usleep(500_000)

            if let elapsed = elapsedProgress(), elapsed >= progress {
                break
            }
        }

        waitForControlsToHide()
        XCUIRemote.shared.press(.select)
        sleep(1)

        return self
    }

    private func waitForPlayback() -> Bool {
        sleep(3)

        for _ in 0 ..< 20 {
            if !snapshotElements().contains(where: { $0.label == L10n.playerLoading }) {
                return true
            }

            sleep(1)
        }

        return false
    }

    /// Presses act on the controls while they are up.
    private func waitForControlsToHide() {
        for _ in 0 ..< 15 where elapsedProgress() != nil {
            sleep(1)
        }
    }

    private func elapsedProgress() -> Double? {
        let elements = snapshotElements()

        guard let elapsed = elements.first(where: { $0.identifier == "playbackElapsedTime" }),
              let remaining = elements.first(where: { $0.identifier == "playbackRemainingTime" })
        else { return nil }

        let elapsedSeconds = seconds(elapsed.label)
        let totalSeconds = elapsedSeconds + seconds(remaining.label)

        return totalSeconds > 0 ? elapsedSeconds / totalSeconds : nil
    }

    private func seconds(_ timestamp: String) -> Double {
        timestamp
            .trimmingPrefix("-")
            .trimmingPrefix("−")
            .split(separator: ":")
            .compactMap { Double($0) }
            .reduce(0) { $0 * 60 + $1 }
    }
}
