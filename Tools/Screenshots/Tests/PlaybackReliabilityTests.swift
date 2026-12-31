//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

#if os(tvOS)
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
///
/// The playback reliability tests need `JF_SERVER` to be `Tools/subtitle_proxy.py`, which can delay subtitle
/// responses, and an app that signed in through it. They use the "Sync" movies of `Scripts/testserver.sh`:
/// the top of the picture encodes the frame number and every subtitle cue says when it starts, so both the
/// position and the subtitle timing are read from the screen.
final class PlaybackReliabilityTests: XCTestCase {

    private var server: ReliabilityServer!
    private var app: XCUIApplication!
    private var robot: Robot!

    // Without an embedded title the server keeps the year in the name.
    private let testMovie = "Test Movie (2024)"
    private let hevcMovie = "Sync HEVC (2022)"
    private let avcMovie = "Sync AVC (2021)"

    override func setUp() async throws {
        continueAfterFailure = false

        let environment = ProcessInfo.processInfo.environment
        server = try await ReliabilityServer.connect(
            url: environment["JF_SERVER"] ?? "http://localhost:8096",
            username: environment["JF_ADMIN_USER"] ?? "tester",
            password: environment["JF_ADMIN_PASSWORD"] ?? "tester"
        )
    }

    @MainActor
    private func launchSignedIn() {
        app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        robot = Robot(app: app)

        if robot.button(L10n.connect).waitForExistence(timeout: 10) {
            let environment = ProcessInfo.processInfo.environment
            robot.signIn(to: server.url, username: environment["JF_USER"] ?? "demo")
        }

        robot.home()
    }

    // MARK: - Movie: transport controls, audio, subtitles, resume

    @MainActor
    func testMoviePlaybackAudioSubtitlesAndResume() async throws {
        launchSignedIn()

        robot.media().library("Movies").item(testMovie)
        attach("Movie detail")
        robot.play()

        let started = try await server.waitForSession(named: testMovie) { $0.positionSeconds > 1 && !$0.isPaused }
        attach("Playing")
        XCTAssertEqual(started.audioStreamIndex, 1, "Expected the default English audio track")

        // The system transport bar must be the AVPlayerViewController one (no Swiftfin overlay).
        XCTAssertFalse(app.otherElements["playbackElapsedTime"].exists)

        // Play / pause from the remote reaches the server.
        XCUIRemote.shared.press(.playPause)
        _ = try await server.waitForSession(named: testMovie) { $0.isPaused }
        attach("Paused")
        XCUIRemote.shared.press(.playPause)
        _ = try await server.waitForSession(named: testMovie) { !$0.isPaused }

        // Subtitles: choose Spanish from the Jellyfin subtitle menu in the transport bar.
        try chooseFromTransportMenu(L10n.subtitles, option: "Spanish")
        let spanish = try await server.waitForSession(named: testMovie, timeout: 60) { $0.subtitleStreamIndex == 4 }
        XCTAssertGreaterThan(spanish.positionSeconds, 1, "Changing subtitles must keep the playback position")
        attach("Spanish subtitles")

        // Audio: switch to the Japanese 5.1 track (requires the server to rebuild the stream).
        try chooseFromTransportMenu(L10n.audio, option: "Japanese")
        let japanese = try await server.waitForSession(named: testMovie, timeout: 60) {
            $0.audioStreamIndex == 2 && !$0.isPaused && $0.positionSeconds > 1
        }
        XCTAssertEqual(japanese.subtitleStreamIndex, 4, "Changing audio must keep the subtitle selection")
        attach("Japanese audio")

        // Subtitles off.
        try chooseFromTransportMenu(L10n.subtitles, option: L10n.off)
        _ = try await server.waitForSession(named: testMovie, timeout: 60) { ($0.subtitleStreamIndex ?? -1) < 0 }

        // Leaving the player with the Menu button stops playback and records the resume point.
        let position = try await server.waitForSession(named: testMovie) { $0.positionSeconds > 5 }.positionSeconds
        try await dismissPlayer()
        try await server.waitForNoSession(named: testMovie)

        let resume = try await server.resumePositionSeconds(itemNamed: testMovie)
        XCTAssertGreaterThan(resume, position - 10, "Resume position was not saved")
        attach("After dismiss")
    }

    // MARK: - Episodes: Next Episode contextual action and queue

    @MainActor
    func testEpisodeNextEpisodeAction() async throws {
        // Watched episodes would make the series resume at the last one, which has no next episode.
        for episode in 1 ... 3 {
            try await server.resetPlayback(itemNamed: "Test Show S01E0\(episode)")
        }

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

        // Jump close to the end so "Next Episode" appears.
        let target = max(0, first.runtimeSeconds - 25)
        try await server.seek(sessionID: first.sessionID, toSeconds: target)

        // Fall back to the remote's skip forward (+10s per click) if the remote seek command was not honored.
        for _ in 0 ..< 20 {
            let current = try await server.waitForSession(id: first.itemID) { _ in true }
            guard current.positionSeconds < target - 2 else { break }

            XCUIRemote.shared.press(.right)
            try await Task.sleep(for: .seconds(1.5))
        }

        _ = try await server.waitForSession(id: first.itemID) { $0.positionSeconds >= target - 2 }

        let next = app.buttons[L10n.nextEpisode]
        XCTAssertTrue(next.waitForExistence(timeout: 20), "Next Episode action did not appear near the end")
        attach("Next Episode action")
        robot.tap(next)

        let second = try await server.waitForSession(type: "Episode", timeout: 60) {
            $0.itemID != first.itemID && $0.positionSeconds > 1
        }
        XCTAssertNotEqual(second.itemID, first.itemID)
        attach("Next episode playing")

        try await dismissPlayer()
        try await server.waitForNoSession(id: second.itemID)
    }

    // MARK: - Playback reliability

    @MainActor
    func testSubtitleSwitchDuringSlowExtractionKeepsPlaying() async throws {
        // With subtitles on from the start, the stream offers every text track to the player.
        try await playSyncMovie(hevcMovie, subtitleLanguage: "spa")

        try await Task.sleep(for: .seconds(8))
        try await server.configureProxy(subtitleDelay: 90)
        try chooseFromTransportMenu(L10n.subtitles, option: "Full")

        try await assertKeepsPlaying(for: 100)
        // The cold extraction is over: the chosen track must have arrived without another selection.
        try await assertSubtitlesMatchPicture(prefix: "EN 0", timeout: 60)
    }

    @MainActor
    func testAudioSwitchDuringSlowExtractionResumes() async throws {
        // With subtitles on from the start, the stream offers every text track to the player.
        try await playSyncMovie(hevcMovie, subtitleLanguage: "spa")
        let french = try await server.streamIndex(itemNamed: hevcMovie, type: "Audio", language: "fr")

        try chooseFromTransportMenu(L10n.subtitles, option: "Full")
        try await Task.sleep(for: .seconds(8))

        try await server.configureProxy(subtitleDelay: 90)
        let position = try readPicture()
        let selected = try chooseFromTransportMenu(L10n.audio, option: "French")

        try await Task.sleep(for: .seconds(max(0, 12 - Date().timeIntervalSince(selected))))
        let first = try readPicture()
        try await Task.sleep(for: .seconds(3))
        let second = try readPicture()
        attach("After the audio switch")

        XCTAssertGreaterThan(second, first + 1, "Playback did not resume within 15 seconds of the audio switch")
        XCTAssertGreaterThan(first, position - 10, "Playback resumed before the old position")
        XCTAssertLessThan(second, position + 30, "Playback resumed past the old position")
        try await server.waitForSession(named: hevcMovie, timeout: 15) { $0.audioStreamIndex == french && !$0.isPaused }
    }

    @MainActor
    func testHEVCSubtitlesMatchThePicture() async throws {
        try await playSyncMovie(hevcMovie)

        try chooseFromTransportMenu(L10n.subtitles, option: "Full")
        try await assertSubtitlesMatchPicture(prefix: "EN 0")

        try await seek(itemNamed: hevcMovie, to: 200)
        try await assertSubtitlesMatchPicture(prefix: "EN 0")

        try chooseFromTransportMenu(L10n.audio, option: "French")
        let french = try await server.streamIndex(itemNamed: hevcMovie, type: "Audio", language: "fr")
        try await server.waitForSession(named: hevcMovie, timeout: 60) { $0.audioStreamIndex == french && !$0.isPaused }
        try await assertSubtitlesMatchPicture(prefix: "EN 0")
    }

    @MainActor
    func testRapidTrackChangesEndOnTheLastChoice() async throws {
        try await playSyncMovie(hevcMovie)
        let french = try await server.streamIndex(itemNamed: hevcMovie, type: "Audio", language: "fr")
        let german = try await server.streamIndex(itemNamed: hevcMovie, type: "Subtitle", language: "de")
        // Early changes are made while subtitles are still being "extracted".
        try await server.configureProxy(subtitleDelay: 20)

        let subtitles = L10n.subtitles
        let audio = L10n.audio
        let changes = [
            (subtitles, "Full"),
            (audio, "French"),
            (subtitles, "Forced"),
            (subtitles, "Spanish"),
            (audio, "English"),
            (subtitles, "German"),
            (subtitles, L10n.off),
            (audio, "French"),
            (subtitles, "Full"),
            (audio, "English"),
            (audio, "French"),
            (subtitles, "Spanish"),
            (subtitles, "Forced"),
            (audio, "English"),
            (subtitles, "Full"),
            (subtitles, L10n.off),
            (audio, "French"),
            (audio, "English"),
            (audio, "French"),
            (subtitles, "German"),
        ]

        for (menu, option) in changes {
            try chooseFromTransportMenu(menu, option: option, isRapid: true)
        }

        try await server.waitForSession(named: hevcMovie, timeout: 60) {
            $0.audioStreamIndex == french && $0.subtitleStreamIndex == german && !$0.isPaused
        }
        try await assertSubtitlesMatchPicture(prefix: "DE ", timeout: 60)
        try await assertKeepsPlaying(for: 15)

        // Nothing that was still loading may replace the last choice later.
        try await server.waitForSession(named: hevcMovie, timeout: 5) {
            $0.audioStreamIndex == french && $0.subtitleStreamIndex == german
        }
    }

    @MainActor
    func testEachSubtitleTrackShowsItsOwnText() async throws {
        // H.264 in TS segments; the other tests cover HEVC in fMP4.
        try await playSyncMovie(avcMovie)

        for (option, prefix) in [("Forced", "EN FORCED "), ("Full", "EN 0"), ("German", "DE "), ("Forced", "EN FORCED ")] {
            try chooseFromTransportMenu(L10n.subtitles, option: option)
            try await assertSubtitlesMatchPicture(prefix: prefix)
            attach("\(option) subtitles")
        }
    }

    @MainActor
    func testSubtitlesOffHidesTheText() async throws {
        try await playSyncMovie(hevcMovie)

        try chooseFromTransportMenu(L10n.subtitles, option: "Full")
        try await assertSubtitlesMatchPicture(prefix: "EN 0")

        try chooseFromTransportMenu(L10n.subtitles, option: L10n.off)

        for _ in 0 ..< 4 {
            try await Task.sleep(for: .seconds(1.5))
            XCTAssertNil(subtitleText(), "Subtitle text is still visible after turning subtitles off")
        }

        attach("Subtitles off")
        try await assertKeepsPlaying(for: 6)
    }

    // MARK: - Playback reliability helpers

    @MainActor
    private func playSyncMovie(_ name: String, subtitleLanguage: String? = nil) async throws {
        try await server.configureProxy(subtitleDelay: 0)
        try await server.setSubtitlePreference(language: subtitleLanguage)
        try await server.resetPlayback(itemNamed: name)
        let requests = try await server.appRequestCount()

        launchSignedIn()

        let requestsAfterLaunch = try await server.appRequestCount()
        XCTAssertGreaterThan(
            requestsAfterLaunch,
            requests,
            "The app is signed in to another server. Uninstall it from the simulator and run again."
        )

        robot.media().library("Movies").item(name)
        robot.play()
        try await server.waitForSession(named: name) { $0.positionSeconds > 1 && !$0.isPaused }
    }

    /// The time of the video frame on screen, from the barcode in the test movie.
    @MainActor
    private func pictureTime() -> Double? {
        let width = 160
        let height = 90

        guard let image = XCUIScreen.main.screenshot().image.cgImage,
              let context = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: width,
                  space: CGColorSpaceCreateDeviceGray(),
                  bitmapInfo: CGImageAlphaInfo.none.rawValue
              ) else { return nil }

        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }

        // Centers of the 16 cells: white, black, then the frame number.
        let cells = (0 ..< 16).map { pixels[5 * width + 5 + 10 * $0] > 127 }

        guard cells[0], !cells[1] else { return nil }

        return Double(cells.dropFirst(2).reduce(0) { $0 * 2 + ($1 ? 1 : 0) }) / 24
    }

    @MainActor
    private func readPicture(file: StaticString = #filePath, line: UInt = #line) throws -> Double {
        guard let time = pictureTime() else {
            attach("No picture")
            return try XCTUnwrap(nil, "The test movie is not on screen", file: file, line: line)
        }

        return time
    }

    @MainActor
    private func assertKeepsPlaying(for duration: TimeInterval) async throws {
        var last = try (date: Date(), time: readPicture())
        let end = last.date.addingTimeInterval(duration)

        while Date() < end {
            try await Task.sleep(for: .seconds(3))
            let current = try (date: Date(), time: readPicture())
            let elapsed = current.date.timeIntervalSince(last.date)

            if current.time - last.time < elapsed / 2 {
                attach("Stalled")
                XCTFail("Playback stalled at \(current.time) s: advanced \(current.time - last.time) s in \(elapsed) s")
                return
            }

            last = current
        }
    }

    @MainActor
    private func subtitleText() -> String? {
        let label = robot.snapshotElements().first { $0.identifier == "externalSubtitleText" }?.label

        return label?.isEmpty == false ? label : nil
    }

    /// Watches cues change and compares the time each one states with the frames around its appearance.
    @MainActor
    private func assertSubtitlesMatchPicture(prefix: String, timeout: TimeInterval = 30) async throws {
        let tolerance = 0.5
        let cueDuration = 2.0
        let deadline = Date().addingTimeInterval(timeout)

        while subtitleText()?.hasPrefix(prefix) != true {
            guard Date() < deadline else {
                attach("Expected subtitle text \(prefix)")
                XCTFail("No subtitle text starting with \"\(prefix)\", visible: \(subtitleText() ?? "none")")
                return
            }

            try await Task.sleep(for: .seconds(1))
        }

        var previous: (before: Double, text: String?)?
        var transitions = 0
        let end = Date().addingTimeInterval(20)

        while transitions < 3, Date() < end {
            let before = try readPicture()
            let text = subtitleText()
            let after = try readPicture()

            if let text {
                XCTAssertTrue(text.hasPrefix(prefix), "Expected \"\(prefix)\" subtitles, got \"\(text)\"")
                let start = try XCTUnwrap(cueStart(text), "No start time in \"\(text)\"")

                if start - tolerance > after || start + cueDuration + tolerance < before {
                    attach("Subtitle out of sync")
                    XCTFail("\"\(text)\" is visible while the picture is at \(before)...\(after) s")
                }

                // The cue appeared between the previous reading and this one, so its start must be in that span.
                if let previous, previous.text != text, after - previous.before < cueDuration {
                    XCTAssertTrue(
                        (previous.before - tolerance ... after + tolerance).contains(start),
                        "\"\(text)\" appeared while the picture was at \(previous.before)...\(after) s"
                    )
                    transitions += 1
                }
            }

            previous = (before, text)
        }

        XCTAssertEqual(transitions, 3, "Subtitle cues did not keep changing")
    }

    private func cueStart(_ text: String) -> Double? {
        let parts = text.split(separator: " ").last?.split(separator: ":").compactMap { Double($0) } ?? []

        return parts.count == 3 ? parts[0] * 3600 + parts[1] * 60 + parts[2] : nil
    }

    @MainActor
    private func seek(itemNamed name: String, to target: Double) async throws {
        let session = try await server.waitForSession(named: name)
        try await server.seek(sessionID: session.sessionID, toSeconds: target)

        // Fall back to the remote's skip forward (+10s per click) if the remote seek command was not honored.
        for _ in 0 ..< 30 {
            try await Task.sleep(for: .seconds(2))

            if let time = pictureTime(), time >= target - 2 {
                return
            }

            XCUIRemote.shared.press(.right)
        }

        attach("Seek failed")
        XCTFail("Unable to seek to \(target) s")
    }

    // MARK: - UI helpers

    /// Opens one of the custom transport bar menus (Subtitles, Audio, ...) and selects an option.
    /// A rapid change does not wait for anything.
    ///
    /// Menu is never pressed here: with the transport bar hidden it would leave the player. The bar hides
    /// on its own.
    ///
    /// Returns when the option was selected.
    @MainActor
    @discardableResult
    private func chooseFromTransportMenu(_ menu: String, option: String, isRapid: Bool = false) throws -> Date {
        // Up shows the transport bar without pausing (Select would pause) and focuses its items.
        if focusedInPlayer()?.elementType != .cell {
            XCUIRemote.shared.press(.up)
        }

        // Transport bar items are cells. The library behind the player has filter buttons with the same names.
        let menuButton = app.cells[menu].firstMatch

        if !menuButton.waitForExistence(timeout: 5) {
            print(app.debugDescription)
            XCTFail("Transport bar menu \(menu) not found")
            return Date()
        }

        focus(menuButton)
        XCUIRemote.shared.press(.select)

        // The label of the current choice starts with "selected, ".
        let choice = app.cells
            .matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", option, "selected, \(option)"))
            .firstMatch

        if !choice.waitForExistence(timeout: 5) {
            print(app.debugDescription)
            XCTFail("Option \(option) not found in \(menu)")
            return Date()
        }

        if !isRapid {
            attach("\(menu) menu")
        }

        focus(choice)
        XCUIRemote.shared.press(.select)
        let selected = Date()

        if !isRapid {
            sleep(1)
        }

        return selected
    }

    @MainActor
    private func focusedInPlayer() -> XCUIElementSnapshot? {
        // Containers of the focused element also report focus, so take the innermost one.
        robot.snapshotElements().last(where: \.hasFocus)
    }

    /// `Robot.focus` takes the first focused element, which in the player is a container of the whole
    /// transport bar, so this follows the innermost one.
    @MainActor
    private func focus(_ element: XCUIElement) {
        for _ in 0 ..< 20 where !element.hasFocus {
            let target = element.frame

            guard let focused = focusedInPlayer(), focused.elementType == .cell else {
                XCUIRemote.shared.press(.up)
                continue
            }

            if abs(target.midY - focused.frame.midY) > target.height / 2 {
                XCUIRemote.shared.press(target.midY < focused.frame.midY ? .up : .down)
            } else {
                XCUIRemote.shared.press(target.midX < focused.frame.midX ? .left : .right)
            }
        }

        XCTAssertTrue(element.hasFocus, "Unable to focus \(element)")
    }

    /// The first Menu press hides any visible controls, the next one leaves the player.
    /// The page behind the player stays in the hierarchy, so the server decides whether playback ended.
    @MainActor
    private func dismissPlayer() async throws {
        for _ in 0 ..< 3 {
            XCUIRemote.shared.press(.menu)
            try await Task.sleep(for: .seconds(3))

            if try await server.sessions().isEmpty {
                return
            }
        }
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

private struct ReliabilityServer {

    struct Session {

        let sessionID: String
        let itemID: String
        let itemName: String
        let itemType: String
        let positionSeconds: Double
        let runtimeSeconds: Double
        let isPaused: Bool
        let audioStreamIndex: Int?
        let subtitleStreamIndex: Int?
    }

    let url: String
    let token: String

    static func connect(url: String, username: String, password: String) async throws -> ReliabilityServer {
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

        return ReliabilityServer(url: url, token: token)
    }

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil) async throws -> Any? {
        var request = URLRequest(url: URL(string: "\(url)\(path)")!)
        request.httpMethod = method
        request.setValue(#"MediaBrowser Token="\#(token)""#, forHTTPHeaderField: "Authorization")

        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, _) = try await URLSession.shared.data(for: request)
        return data.isEmpty ? nil : try JSONSerialization.jsonObject(with: data)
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

    // MARK: - Test movie state

    private func userID() async throws -> String {
        let users = try await request("/Users") as? [[String: Any]] ?? []
        let demo = try XCTUnwrap(users.first { ($0["Name"] as? String) == (ProcessInfo.processInfo.environment["JF_USER"] ?? "demo") })

        return try XCTUnwrap(demo["Id"] as? String)
    }

    /// Whether playback starts with subtitles, and in which language.
    func setSubtitlePreference(language: String?) async throws {
        var configuration: [String: Any] = [
            "SubtitleMode": language == nil ? "None" : "Always",
            "PlayDefaultAudioTrack": true,
            "RememberAudioSelections": false,
            "RememberSubtitleSelections": false,
            "EnableNextEpisodeAutoPlay": true,
        ]
        configuration["SubtitleLanguagePreference"] = language

        _ = try await request("/Users/Configuration?userId=\(userID())", method: "POST", body: configuration)
    }

    private func item(named name: String) async throws -> (userID: String, item: [String: Any]) {
        let userID = try await userID()

        let path = "/Items?userId=\(userID)&recursive=true&includeItemTypes=Movie,Episode&fields=MediaStreams"
        let result = try await request(path) as? [String: Any]
        let items = result?["Items"] as? [[String: Any]] ?? []
        let item = try XCTUnwrap(items.first { ($0["Name"] as? String) == name }, "Missing \(name), run Scripts/testserver.sh setup")

        return (userID, item)
    }

    /// Starts the next playback from the beginning.
    func resetPlayback(itemNamed name: String) async throws {
        let (userID, item) = try await item(named: name)
        let itemID = try XCTUnwrap(item["Id"] as? String)

        _ = try await request(
            "/UserItems/\(itemID)/UserData?userId=\(userID)",
            method: "POST",
            body: ["PlaybackPositionTicks": 0, "Played": false]
        )
    }

    /// `language` is a prefix: servers report both ISO 639-1 and 639-2 codes.
    func streamIndex(itemNamed name: String, type: String, language: String) async throws -> Int {
        let streams = try await item(named: name).item["MediaStreams"] as? [[String: Any]] ?? []
        let stream = streams.first {
            ($0["Type"] as? String) == type && ($0["Language"] as? String)?.hasPrefix(language) == true
        }

        return try XCTUnwrap(stream?["Index"] as? Int, "No \(language) \(type) stream in \(name): \(streams)")
    }

    // MARK: - Subtitle proxy

    func configureProxy(subtitleDelay: Int) async throws {
        let response = try? await request("/_proxy/config", method: "POST", body: ["delay": subtitleDelay])

        _ = try XCTUnwrap(response as? [String: Any], "JF_SERVER must be Tools/subtitle_proxy.py for this test")
    }

    func appRequestCount() async throws -> Int {
        let stats = try await request("/_proxy/stats") as? [String: Any]

        return try XCTUnwrap(stats?["requests"] as? Int)
    }

    func resumePositionSeconds(itemNamed name: String) async throws -> Double {
        let users = try await request("/Users") as? [[String: Any]] ?? []
        let demo = try XCTUnwrap(users.first { ($0["Name"] as? String) == (ProcessInfo.processInfo.environment["JF_USER"] ?? "demo") })
        let userID = try XCTUnwrap(demo["Id"] as? String)

        let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? name
        let result = try await request("/Items?userId=\(userID)&recursive=true&searchTerm=\(encoded)&fields=UserData") as? [String: Any]
        let items = result?["Items"] as? [[String: Any]] ?? []
        let item = try XCTUnwrap(items.first { ($0["Name"] as? String) == name })
        let userData = item["UserData"] as? [String: Any]

        return Double(userData?["PlaybackPositionTicks"] as? Int ?? 0) / 10_000_000
    }
}
#endif
