//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import XCTest

/// End-to-end tests for the native (`AVPlayerViewController`) tvOS player.
///
/// The UI is driven with the Siri Remote, and the Jellyfin server's session API is used as the oracle
/// for what is actually playing: item, play state, and the selected audio and subtitle streams.
///
/// Configure with environment variables (prefix with `TEST_RUNNER_` when using `xcodebuild test`):
/// - `JF_SERVER` (default `http://localhost:8096`)
/// - `JF_USER` (default `demo`, must not have a password) - the account the app signs in with
/// - `JF_ADMIN_USER` / `JF_ADMIN_PASSWORD` (default `tester` / `tester`) - used to read sessions
final class NativePlaybackTests: XCTestCase {

    private var server: Server!
    private var movie: Server.Fixture!
    private var app: XCUIApplication!
    private var robot: Robot!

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
    private func launchSignedIn(environment: [String: String] = [:]) {
        app = XCUIApplication()
        app.launchEnvironment.merge(environment) { $1 }
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-playbackDiagnostics", "-navigationDiagnostics"]
        app.launch()
        robot = Robot(app: app)

        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in
            robot.button(L10n.home).exists || robot.button(L10n.connect).exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed, "App did not reach Home or sign-in")

        if robot.button(L10n.connect).exists {
            let environment = ProcessInfo.processInfo.environment
            robot.signIn(to: server.url, username: environment["JF_USER"] ?? "demo")
        }

        robot.home()
        XCTAssertFalse(app.otherElements["nativePlaybackDiagnostics"].exists, "Returning Home must not start hero playback")
    }

    // MARK: - Movie: transport controls, audio, subtitles, resume

    @MainActor
    func testMoviePlaybackAudioSubtitlesAndResume() async throws {
        launchSignedIn()

        robot.media().library("Movies").item(movie.name)
        attach("Movie detail")
        robot.play()

        let started = try await server.waitForSession(id: movie.id) { $0.positionSeconds > 1 && !$0.isPaused }
        attach("Playing")
        XCTAssertTrue(started.canSeek, "Remote clients must be told that seeking is available")

        // The system transport bar must be the AVPlayerViewController one (no Swiftfin overlay).
        XCTAssertFalse(app.otherElements["playbackElapsedTime"].exists)

        // Play / pause from the remote reaches the server.
        XCUIRemote.shared.press(.playPause)
        _ = try await server.waitForSession(id: movie.id) { $0.isPaused }
        attach("Paused")
        XCUIRemote.shared.press(.playPause)
        _ = try await server.waitForSession(id: movie.id) { !$0.isPaused }

        // Jellyfin can remember the audio selection from earlier runs of this fixture.
        if started.audioStreamIndex != 1 {
            try chooseFromTransportMenu(L10n.audio, option: "English")
            _ = try await server.waitForSession(id: movie.id) { $0.audioStreamIndex == 1 }
        }

        // Subtitles: choose Spanish from the Jellyfin subtitle menu in the transport bar.
        try chooseFromTransportMenu(L10n.subtitles, option: "Spanish")
        let spanish = try await server.waitForSession(id: movie.id, timeout: 60) { $0.subtitleStreamIndex == 4 }
        XCTAssertGreaterThan(spanish.positionSeconds, 1, "Changing subtitles must keep the playback position")
        attach("Spanish subtitles")

        // Audio: switch to the Japanese 5.1 track (requires the server to rebuild the stream).
        try chooseFromTransportMenu(L10n.audio, option: "Japanese")
        let japanese = try await server.waitForSession(id: movie.id, timeout: 60) {
            $0.audioStreamIndex == 2 && !$0.isPaused && $0.positionSeconds > 1
        }
        XCTAssertEqual(japanese.subtitleStreamIndex, 4, "Changing audio must keep the subtitle selection")
        attach("Japanese audio")

        // Subtitles off.
        try chooseFromTransportMenu(L10n.subtitles, option: L10n.off)
        let stoppedCaptions = try await server.waitForSession(id: movie.id, timeout: 60) { ($0.subtitleStreamIndex ?? -1) < 0 }

        // Leaving the player with the Menu button stops playback and records the resume point.
        // Move past Jellyfin's minimum resume percentage before testing persistence.
        let resumeTarget = stoppedCaptions.runtimeSeconds * 0.35
        try await server.seek(sessionID: stoppedCaptions.sessionID, toSeconds: resumeTarget)
        let position = try await server.waitForSession(id: movie.id) { $0.positionSeconds >= resumeTarget - 2 }.positionSeconds
        dismissPlayer()
        try await server.waitForNoSession(id: movie.id)

        let resume = try await server.resumePositionSeconds(itemID: movie.id)
        XCTAssertGreaterThan(resume, position - 10, "Resume position was not saved")
        attach("After dismiss")
    }

    // MARK: - Native subtitle timing

    @MainActor
    func testExternalSubtitleSelectionAndOff() async throws {
        launchSignedIn()
        let fixture = try await server.fixture(fileName: "HEVC Sample (2023).mp4")
        robot.media().library("Movies").item(fixture.name)
        robot.play()
        let session = try await server.waitForSession(id: fixture.id) { $0.positionSeconds > 1 }

        try chooseFromTransportMenu(L10n.subtitles, option: "Spanish")
        try await waitForNativeCaptions(["Subtítulo en español"])
        attach("External Spanish subtitle")
        try chooseFromTransportMenu(L10n.subtitles, option: L10n.off)
        try await waitForNativeCaptions([])
        dismissPlayer()
        try await server.waitForNoSession(id: session.itemID)
    }

    // MARK: - Episode continuity

    @MainActor
    func testNativeSubtitleTimingAfterSeekAndTrackChanges() async throws {
        launchSignedIn()
        robot.media().library("Movies").item(movie.name)
        robot.play()
        let session = try await server.waitForSession(id: movie.id) { $0.positionSeconds > 1 }

        try chooseFromTransportMenu(L10n.subtitles, option: "English")
        _ = try await server.waitForSession(id: session.itemID, timeout: 60) { $0.subtitleStreamIndex == 3 }
        try await server.play(sessionID: session.sessionID)
        try await waitForNativeTransport(paused: false)
        try await server.seek(sessionID: session.sessionID, toSeconds: 35)
        try await waitForNativeCaptions(["English subtitle line two"], near: 35)
        try await server.seek(sessionID: session.sessionID, toSeconds: 5)
        try await waitForNativeCaptions(["English subtitle line one"], near: 5)
        attach("English cue after backward seek")

        XCUIRemote.shared.press(.playPause)
        _ = try await server.waitForSession(id: session.itemID) { $0.isPaused }
        try await server.seek(sessionID: session.sessionID, toSeconds: 30)
        _ = try await server.waitForSession(id: session.itemID) { $0.isPaused && abs($0.positionSeconds - 30) < 1 }
        try await server.play(sessionID: session.sessionID)
        try await waitForNativeTransport(paused: false)
        try await waitForNativeCaptions(["English subtitle line two"], near: 30)
        attach("English cue after forward seek")

        try chooseFromTransportMenu(L10n.subtitles, option: "Spanish")
        try await waitForNativeCaptions(["Subtítulo en español"])
        attach("Spanish cue after track change")

        try chooseFromTransportMenu(L10n.subtitles, option: L10n.off)
        try await waitForNativeCaptions([])
        dismissPlayer()
        try await server.waitForNoSession(id: session.itemID)
    }

    @MainActor
    func testEpisodeAutoplayAndContinueWatchingKeepSubtitleChoice() async throws {
        launchSignedIn()

        robot.media().library("Shows")
        let series = robot.buttons(containing: "test show").firstMatch.exists
            ? robot.buttons(containing: "test show").firstMatch
            : robot.largest(robot.buttons(containing: "Test Show"))
        robot.tap(series)
        attach("Series")

        // Play the first episode from the series page.
        robot.play()
        let first = try await server.waitForSession(type: "Episode") { $0.positionSeconds > 1 }
        attach("Episode playing")

        try chooseFromTransportMenu(L10n.subtitles, option: "English")
        _ = try await server.waitForSession(id: first.itemID) { $0.subtitleStreamIndex == 2 && !$0.isPaused }

        // Cross the real end of playback instead of depending on AVKit's
        // contextual button focus, which tvOS does not always expose to XCTest.
        let target = max(0, first.runtimeSeconds - 8)
        try await server.seek(sessionID: first.sessionID, toSeconds: target)
        let second = try await server.waitForSession(type: "Episode", timeout: 35) {
            $0.itemID != first.itemID && $0.positionSeconds > 1 && !$0.isPaused
        }
        let expected = try await server.fixture(fileName: "Test Show S01E02.mkv")
        XCTAssertEqual(second.itemID, expected.id)
        XCTAssertEqual(second.subtitleStreamIndex, 2)
        attach("Next episode playing")

        dismissPlayer()
        try await server.waitForNoSession(id: second.itemID)

        // Pick an episode the client has never opened. The new process cannot
        // inherit the old playback queue or its in-memory track selections.
        try await server.markPlayed(itemID: second.itemID)
        let third = try await server.fixture(fileName: "Test Show S01E03.mkv")
        launchSignedIn()
        let carousel = app.descendants(matching: .any)["upNext"].firstMatch
        let buttonTypes = [XCUIElement.ElementType.button, .popUpButton].map(\.rawValue)
        let episode = carousel.descendants(matching: .any)
            .matching(NSPredicate(format: "elementType IN %@ AND label CONTAINS %@", buttonTypes, third.name))
            .firstMatch
        robot.tap(episode)
        let continued = try await server.waitForSession(id: third.id) { $0.positionSeconds > 1 && !$0.isPaused }
        XCTAssertEqual(continued.subtitleStreamIndex, 2)
        attach("Continue watching from Home")

        dismissPlayer()
        try await server.waitForNoSession(id: third.id)
    }

    /// Media segments come from a DEBUG fixture because the test server has no segment provider.
    @MainActor
    func testSkipRecapAndNextEpisodePromptFocus() async throws {
        launchSignedIn(environment: ["JF_MEDIA_SEGMENTS": "Recap:2-60,Outro:150-179"])

        robot.media().library("Shows")
        let series = robot.buttons(containing: "test show").firstMatch.exists
            ? robot.buttons(containing: "test show").firstMatch
            : robot.largest(robot.buttons(containing: "Test Show"))
        robot.tap(series)
        robot.play()
        let first = try await server.waitForSession(type: "Episode") { $0.positionSeconds > 2 && !$0.isPaused }

        // Skip Recap is offered inside the recap and seeks to its end.
        // AVKit does not expose contextual action buttons to XCTest, so read them from diagnostics.
        try await waitForContextualActions(["segment:fixture-0"])
        // AVKit hides contextual actions while the launch transport bar is up; let it fade.
        sleep(7)
        attach("Skip Recap offered")
        XCUIRemote.shared.press(.select)
        let skipped = try await server.waitForSession(id: first.itemID, timeout: 15) { $0.positionSeconds >= 59 }
        XCTAssertLessThan(skipped.positionSeconds, 90, "Skip Recap must land at the end of the recap")
        try await waitForContextualActions([])

        // The up-next prompt focuses Next Episode, so a single Select advances.
        try await server.seek(sessionID: first.sessionID, toSeconds: 155)
        let expected = try await server.fixture(fileName: "Test Show S01E02.mkv")
        try await waitForContextualActions(["next.cancel", "next:\(expected.id)"])
        sleep(1)
        attach("Up next prompt")
        XCUIRemote.shared.press(.select)
        let started = Date()
        let second = try await server.waitForSession(type: "Episode", timeout: 20) {
            $0.itemID != first.itemID && $0.positionSeconds >= 0
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 8.5, "Select must hit Next Episode, not Cancel or the countdown")
        XCTAssertEqual(second.itemID, expected.id)
        attach("Next episode playing")

        dismissPlayer()
        try await server.waitForNoSession(id: second.itemID)
    }

    // MARK: - UI helpers

    @MainActor
    private func nativeDiagnostics() throws -> [String: Any] {
        let text = try XCTUnwrap(app.otherElements["nativePlaybackDiagnostics"].value as? String)
        let data = try XCTUnwrap(text.data(using: .utf8))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @MainActor
    private func waitForContextualActions(_ expected: [String], timeout: TimeInterval = 15) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        var last: Any?
        while Date() < deadline {
            last = try nativeDiagnostics()["contextualActions"]
            if last as? [String] == expected {
                return
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTFail("Expected contextual actions \(expected), last \(String(describing: last))")
        throw CancellationError()
    }

    @MainActor
    private func waitForNativeTransport(paused: Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if try nativeDiagnostics()["requestedPaused"] as? Bool == paused {
                return
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("Native transport did not become \(paused ? "paused" : "playing")")
        throw CancellationError()
    }

    @MainActor
    private func waitForNativeCaptions(_ captions: [String], near position: Double? = nil) async throws {
        let diagnostics = app.otherElements["nativePlaybackDiagnostics"]
        let deadline = Date().addingTimeInterval(15)
        var last: String?
        while Date() < deadline {
            last = diagnostics.value as? String
            if let data = last?.data(using: .utf8),
               let value = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let actual = value["captions"] as? [String],
               let seconds = value["position"] as? Double,
               actual.sorted() == captions.sorted(),
               position.map({ seconds >= $0 - 1 && seconds <= $0 + 3 }) ?? true {
                return
            }
            try await Task.sleep(for: .milliseconds(300))
        }
        XCTFail(
            "Native subtitle timing mismatch. Expected \(captions) near \(String(describing: position)); last \(last ?? "missing diagnostics")"
        )
        throw CancellationError()
    }

    @MainActor
    private func showTransportBar() {
        XCUIRemote.shared.press(.select)
        sleep(1)
    }

    /// Opens one of the custom transport bar menus (Subtitles, Audio, ...) and selects an option.
    @MainActor
    private func chooseFromTransportMenu(_ menu: String, option: String) throws {
        let wasPaused = try XCTUnwrap(nativeDiagnostics()["requestedPaused"] as? Bool)
        showTransportBar()

        // AVKit exposes transport menu controls as collection cells. The item detail
        // page underneath also has Audio/Subtitles buttons, which must not be selected.
        let menuButton = app.cells.matching(NSPredicate(format: "label == %@", menu)).firstMatch

        if !menuButton.waitForExistence(timeout: 5) {
            print(app.debugDescription)
            XCTFail("Transport bar menu \(menu) not found")
            return
        }

        // AVKit initially focuses the scrubber, whose accessibility frame covers the
        // screen. Move into the menu row before using geometric focus navigation.
        XCUIRemote.shared.press(.up)
        robot.focus(menuButton)
        XCUIRemote.shared.press(.select)
        sleep(1)

        // The detail page remains underneath AVKit and includes audio language
        // text. Restrict selection to the transport menu's actionable cells.
        let choice = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", option)).firstMatch

        if !choice.waitForExistence(timeout: 5) {
            print(app.debugDescription)
            XCTFail("Option \(option) not found in \(menu)")
            return
        }

        attach("\(menu) menu")
        robot.focus(choice)
        XCUIRemote.shared.press(.select)
        sleep(1)

        // Hide the transport bar again.
        XCUIRemote.shared.press(.menu)
        sleep(1)

        // Select can pause AVKit while revealing its controls. Opening a test menu
        // must preserve the transport state so a track-change check does not wait on a paused clock.
        if try nativeDiagnostics()["requestedPaused"] as? Bool != wasPaused {
            XCUIRemote.shared.press(.playPause)
            sleep(1)
        }
    }

    @MainActor
    private func dismissPlayer() {
        // First Menu press hides any visible controls, the next ones leave the player.
        for _ in 0 ..< 3 {
            XCUIRemote.shared.press(.menu)
            sleep(2)

            // The detail page remains in the accessibility tree beneath the player.
            // Its Play button cannot prove that the native presentation was dismissed.
            if !app.otherElements["nativePlaybackDiagnostics"].exists {
                return
            }
        }
        XCTFail("Native player did not dismiss after Menu presses")
    }

    @MainActor
    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

// MARK: - Jellyfin server oracle

struct Server {

    struct Fixture {

        let id: String
        let name: String
    }

    func fixture(fileName: String) async throws -> Fixture {
        let result = try await request("/Items?recursive=true&includeItemTypes=Movie,Episode&fields=Path") as? [String: Any]
        let items = result?["Items"] as? [[String: Any]] ?? []
        let item = try XCTUnwrap(items.first {
            ($0["Path"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent == fileName } == true
        }, "Missing generated fixture \(fileName)")
        return try Fixture(id: XCTUnwrap(item["Id"] as? String), name: XCTUnwrap(item["Name"] as? String))
    }

    struct Session {

        let sessionID: String
        let itemID: String
        let itemName: String
        let itemType: String
        let positionSeconds: Double
        let runtimeSeconds: Double
        let isPaused: Bool
        let canSeek: Bool
        let audioStreamIndex: Int?
        let subtitleStreamIndex: Int?
    }

    let url: String
    let token: String

    static func connect(url: String, username: String, password: String) async throws -> Server {
        var request = URLRequest(url: URL(string: "\(url)/Users/AuthenticateByName")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(
            #"MediaBrowser Client="SwiftfinUITests", Device="Simulator", DeviceId="swiftfin-ui-tests", Version="1.0""#,
            forHTTPHeaderField: "Authorization"
        )
        request.httpBody = try JSONSerialization.data(withJSONObject: ["Username": username, "Pw": password])

        let (data, _) = try await URLSession.shared.data(for: request)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let token = try XCTUnwrap(json["AccessToken"] as? String, "Unable to sign in to \(url) as \(username)")

        return Server(url: url, token: token)
    }

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil) async throws -> Any? {
        var request = URLRequest(url: URL(string: "\(url)\(path)")!)
        request.httpMethod = method
        request.setValue(#"MediaBrowser Token="\#(token)""#, forHTTPHeaderField: "Authorization")

        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        guard (200 ..< 300).contains(http.statusCode) else {
            throw NSError(
                domain: "PlaybackTestServer",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode) for \(path)"]
            )
        }

        return data.isEmpty ? nil : try JSONSerialization.jsonObject(with: data)
    }

    /// Keep resume points and "next up" deterministic across repeated test runs.
    /// Only generated fixtures on the designated test account are reset.
    func resetFixtures() async throws {
        let userID = try await playbackUserID()
        let result =
            try await request("/Items?userId=\(userID)&recursive=true&includeItemTypes=Movie,Episode&fields=Path") as? [String: Any]
        for item in result?["Items"] as? [[String: Any]] ?? [] {
            let fixtureFiles: Set<String> = [
                "Test Movie (2024).mkv",
                "HEVC Sample (2023).mp4",
                "Sync AVC (2021).mkv",
                "Sync HEVC (2022).mkv",
                "Test Show S01E01.mkv",
                "Test Show S01E02.mkv",
                "Test Show S01E03.mkv",
            ]
            guard let path = item["Path"] as? String,
                  fixtureFiles.contains(URL(fileURLWithPath: path).lastPathComponent),
                  let id = item["Id"] as? String else { continue }

            _ = try await request("/UserItems/\(id)/UserData?userId=\(userID)", method: "POST", body: [
                "PlaybackPositionTicks": 0,
                "Played": false,
                "PlayCount": 0,
            ])
        }
    }

    func markPlayed(itemID: String) async throws {
        let userID = try await playbackUserID()
        _ = try await request("/UserPlayedItems/\(itemID)?userId=\(userID)", method: "POST")
    }

    func setResumePosition(itemID: String, seconds: Double) async throws {
        let userID = try await playbackUserID()
        _ = try await request("/UserItems/\(itemID)/UserData?userId=\(userID)", method: "POST", body: [
            "PlaybackPositionTicks": Int(seconds * 10_000_000),
            "Played": false,
            "PlayCount": 1,
        ])
    }

    func playbackUserID() async throws -> String {
        let users = try await request("/Users") as? [[String: Any]] ?? []
        let username = ProcessInfo.processInfo.environment["JF_USER"] ?? "demo"
        let user = try XCTUnwrap(users.first { ($0["Name"] as? String) == username })
        return try XCTUnwrap(user["Id"] as? String)
    }

    func deepLink(kind: String, itemID: String) async throws -> URL {
        let info = try await request("/System/Info/Public") as? [String: Any]
        let serverID = try XCTUnwrap(info?["Id"] as? String)
        let userID = try await playbackUserID()
        return try XCTUnwrap(URL(string: "swiftfinx://\(kind)/\(itemID)?server=\(serverID)&user=\(userID)"))
    }

    func movieLibraryID() async throws -> String {
        let userID = try await playbackUserID()
        let result = try await request("/UserViews?userId=\(userID)") as? [String: Any]
        let views = result?["Items"] as? [[String: Any]] ?? []
        return try XCTUnwrap(views.first { ($0["Name"] as? String) == "Movies" }?["Id"] as? String)
    }

    /// Sessions of the app under test that are currently playing something.
    func sessions() async throws -> [Session] {
        let values = try await request("/Sessions?activeWithinSeconds=60") as? [[String: Any]] ?? []

        return values.compactMap { session in
            guard (session["Client"] as? String)?.contains("SwiftfinUITests") != true,
                  let item = session["NowPlayingItem"] as? [String: Any],
                  let state = session["PlayState"] as? [String: Any] else { return nil }

            return Session(
                sessionID: session["Id"] as? String ?? "",
                itemID: item["Id"] as? String ?? "",
                itemName: item["Name"] as? String ?? "",
                itemType: item["Type"] as? String ?? "",
                positionSeconds: Double(state["PositionTicks"] as? Int ?? 0) / 10_000_000,
                runtimeSeconds: Double(item["RunTimeTicks"] as? Int ?? 0) / 10_000_000,
                isPaused: state["IsPaused"] as? Bool ?? false,
                canSeek: state["CanSeek"] as? Bool ?? false,
                audioStreamIndex: state["AudioStreamIndex"] as? Int,
                subtitleStreamIndex: state["SubtitleStreamIndex"] as? Int
            )
        }
    }

    @discardableResult
    func waitForSession(
        named name: String? = nil,
        type: String? = nil,
        id: String? = nil,
        timeout: TimeInterval = 45,
        file: StaticString = #filePath,
        line: UInt = #line,
        where predicate: (Session) -> Bool = { _ in true }
    ) async throws -> Session {
        let deadline = Date().addingTimeInterval(timeout)
        var last: [Session] = []

        while Date() < deadline {
            last = try await sessions()

            if let match = last.first(where: {
                (name == nil || $0.itemName == name)
                    && (type == nil || $0.itemType == type)
                    && (id == nil || $0.itemID == id)
                    && predicate($0)
            }) {
                return match
            }

            try await Task.sleep(for: .seconds(1))
        }

        XCTFail("Timed out waiting for session \(name ?? type ?? id ?? "?"). Last: \(last)", file: file, line: line)
        throw CancellationError()
    }

    func waitForSession(id: String, timeout: TimeInterval = 45, where predicate: (Session) -> Bool) async throws -> Session {
        try await waitForSession(named: nil, type: nil, id: id, timeout: timeout, where: predicate)
    }

    func waitForNoSession(named name: String? = nil, id: String? = nil, timeout: TimeInterval = 30) async throws {
        let deadline = Date().addingTimeInterval(timeout)

        while Date() < deadline {
            let playing = try await sessions().contains { (name == nil || $0.itemName == name) && (id == nil || $0.itemID == id) }

            if !playing {
                return
            }

            try await Task.sleep(for: .seconds(1))
        }

        XCTFail("Playback of \(name ?? id ?? "?") did not stop")
    }

    func seek(sessionID: String, toSeconds seconds: Double) async throws {
        let ticks = Int(seconds * 10_000_000)
        _ = try await request("/Sessions/\(sessionID)/Playing/Seek?seekPositionTicks=\(ticks)", method: "POST")
    }

    func play(sessionID: String) async throws {
        _ = try await request("/Sessions/\(sessionID)/Playing/Unpause", method: "POST")
    }

    func resumePositionSeconds(itemID: String) async throws -> Double {
        let userID = try await playbackUserID()
        let userData = try await request("/UserItems/\(itemID)/UserData?userId=\(userID)") as? [String: Any]
        let ticks = try XCTUnwrap(userData?["PlaybackPositionTicks"] as? Int)
        return Double(ticks) / 10_000_000
    }
}
