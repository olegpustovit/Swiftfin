//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Combine
import Defaults
import Foundation
import JellyfinAPI
import Logging

@MainActor
@Observable
@StatefulObservable
final class MediaSession {

    typealias ItemResolver = @MainActor (PlaybackIntent, PlaybackProfile, UserSession) async throws -> MediaPlayerItem

    private let resolveItem: ItemResolver?
    private let bitrateCache = MediaPlayerItemResolver.BitrateCache()

    @CasePathable
    enum Action {

        case cancel
        case error
        case _resolve(intent: PlaybackIntent, id: UUID)
        case _beginPlayback(id: UUID)

        var transition: Transition {
            switch self {
            case .cancel:
                .to(.stopped)
            case .error:
                .none
            case ._resolve:
                .to(.loadingItem, then: .preparing).invalid(.stopped).onRepeat(.cancel)
            case ._beginPlayback:
                .to(.playback).required(.preparing)
            }
        }
    }

    enum State {

        case initial
        case loadingItem
        case preparing
        case playback
        case error
        case stopped
    }

    enum PlaybackEvent {

        case positionChanged
        case seekRequested(PlaybackTimeline.Seek, origin: Duration)
        case seekCompleted(PlaybackTimeline.Seek, position: Duration?, hasPendingSeek: Bool)
    }

    @ObservationIgnored
    private let playbackEventSubject = PassthroughSubject<PlaybackEvent, Never>()

    var playbackEvents: AnyPublisher<PlaybackEvent, Never> {
        playbackEventSubject.eraseToAnyPublisher()
    }

    enum PlaybackRequestStatus {

        case playing
        case paused
    }

    let id = UUID()
    var commandError: String?
    private(set) var failureMessage: String?
    private(set) var intent: PlaybackIntent
    private(set) var isSeeking = false
    private var isAdvancingQueue = false
    let logger = Logger.swiftfin()
    private(set) var playbackItem: MediaPlayerItem?
    private(set) var playbackRequestStatus: PlaybackRequestStatus = .playing {
        didSet {
            if playbackRequestStatus == .paused {
                endSpeedBoost()
            }
        }
    }

    private(set) var playbackState = PlaybackState()
    private(set) var player: any MediaPlayer?
    private(set) var localPlayer: any MediaPlayer?
    private let progressReporter: MediaProgressReporter
    let queue: any MediaPlayerQueue?

    private var preferredRate = Defaults[.VideoPlayer.Playback.playbackRate]
    private(set) var speedBoostRate: Double?
    private(set) var rewindRate: Double?

    var isRewinding: Bool {
        rewindRate != nil
    }

    var rate: Double {
        get {
            can(.changePlaybackRate) ? (speedBoostRate ?? preferredRate) : 1
        }
        set {
            guard can(.changePlaybackRate) else { return }

            speedBoostRate = nil
            preferredRate = newValue
            Defaults[.VideoPlayer.Playback.playbackRate] = newValue
            player?.setRate(effectiveRate)
        }
    }

    var effectiveRate: Double {
        // Live streams can't be played ahead of their source, and the saved rate is kept for other media
        guard !item.isLiveStream else { return 1 }

        let range = player?.supportedRates ?? 0.1 ... 5
        return min(max(rate, range.lowerBound), range.upperBound)
    }

    func beginSpeedBoost(_ rate: Double) -> Bool {
        guard can(.boostPlaybackSpeed), speedBoostRate == nil, rate.isFinite, let player else { return false }

        let target = min(rate, player.supportedRates.upperBound)
        guard target > effectiveRate else { return false }

        speedBoostRate = target
        player.setRate(target)
        return true
    }

    @discardableResult
    func endSpeedBoost() -> Double? {
        guard speedBoostRate != nil else { return nil }

        speedBoostRate = nil
        player?.setRate(effectiveRate)
        return effectiveRate
    }

    var isRemotePlayback: Bool {
        player?.playbackLocation == .remote
    }

    private struct StreamChange {

        let item: MediaPlayerItem
        let previous: PlaybackIntent
    }

    private enum StartupKind {

        case initial
        case withoutSubtitles
        case replacement
        case rollback
        case handoff

        var isStreamChange: Bool {
            self == .replacement || self == .rollback
        }
    }

    private enum StartupError: Error {

        case timedOut
    }

    private struct StartupWindow {

        let timeout: Duration
        let hardDeadline: ContinuousClock.Instant
        var deadline: ContinuousClock.Instant
        var sawDuration = false
        var sawSeekability = false

        init(timeout: Duration) {
            let now = ContinuousClock.now
            self.timeout = timeout
            hardDeadline = now.advanced(by: timeout * 2)
            deadline = now.advanced(by: timeout)
        }

        mutating func recordProgress() {
            deadline = min(hardDeadline, ContinuousClock.now.advanced(by: timeout))
        }
    }

    private var streamChange: StreamChange?

    var isChangingStream: Bool {
        streamChange != nil
    }

    var menuItem: MediaPlayerItem? {
        streamChange?.item ?? playbackItem
    }

    @ObservationIgnored
    private var startupKind: StartupKind = .initial
    @ObservationIgnored
    private var startupWatchdog: AnyCancellable?
    @ObservationIgnored
    private var startupWindow: StartupWindow?
    @ObservationIgnored
    private var resolutionError: Error?

    @ObservationIgnored
    private var handoffRecovery: (player: any MediaPlayer, intent: PlaybackIntent)?
    @ObservationIgnored
    private var transferTask: Task<Void, Error>?
    @ObservationIgnored
    private var transferID = UUID()

    private(set) var seconds: Duration = .zero
    private(set) var observedSeconds: Duration = .zero
    private(set) var hasPlaybackPosition = false

    @ObservationIgnored
    private var hasReportedPlayback = false
    @ObservationIgnored
    private lazy var playbackTransitions = MediaPlaybackTransitions(mediaSession: self)
    @ObservationIgnored
    private var resolutionID = UUID()
    @ObservationIgnored
    private var resolutionTask: AnyCancellable?
    @ObservationIgnored
    private var isBeginningPlayback = false
    @ObservationIgnored
    private var acceptsInitialPosition = false
    @ObservationIgnored
    private var queueAdvanceTask: AnyCancellable?
    @ObservationIgnored
    private var seekDispatchTask: AnyCancellable?
    @ObservationIgnored
    private var seekTimeoutTask: AnyCancellable?
    @ObservationIgnored
    private var sessionObservation: AnyCancellable?
    @ObservationIgnored
    private var lifecycleObservation: AnyCancellable?
    @ObservationIgnored
    private var timeline = PlaybackTimeline()
    let userSession: UserSession

    var hasActivePlayback: Bool {
        player != nil && state != .error && state != .stopped
    }

    var isActivelyPlaying: Bool {
        state == .playback && playbackState.isReady && playbackRequestStatus == .playing
            && playbackState.isPlaying && !isRewinding && activity == nil
    }

    enum Activity: Equatable {

        case loading
        case buffering
        case seeking
        case switchingDisplay
    }

    var activity: Activity? {
        switch state {
        case .initial, .loadingItem:
            return .loading
        case .preparing where !playbackState.isReady:
            return .loading
        case .error, .stopped:
            return nil
        case .preparing, .playback:
            break
        }

        if isAdvancingQueue {
            return .loading
        }

        if isSeeking || playbackState.isSeeking {
            return .seeking
        }

        if playbackState.isWaitingForDisplay {
            return .switchingDisplay
        }

        return playbackState.isBuffering ? .buffering : nil
    }

    var item: BaseItemDto {
        playbackItem?.baseItem ?? intent.item
    }

    var itemRuntime: Duration? {
        if let playbackItem {
            return playbackItem.runtime
        }

        return intent.item.runtime
    }

    var progressPosition: Duration {
        if hasPlaybackPosition || seconds > .zero {
            return seconds
        }

        return intent.configuration.startPosition(for: intent.item)
    }

    var duration: Duration? {
        playbackState.duration ?? itemRuntime
    }

    var nextChapterStart: Duration? {
        playbackItem?.chapters.split(after: seconds, sortedBy: \.startSeconds).after.first?.startSeconds
    }

    var previousChapterStart: Duration? {
        guard let started = playbackItem?.chapters.split(after: seconds, sortedBy: \.startSeconds).atOrBefore,
              let current = started.last,
              let previous = started.dropLast().last else { return nil }

        return seconds - current.startSeconds > .seconds(3) ? current.startSeconds : previous.startSeconds
    }

    var playbackBitrate: PlaybackBitrate {
        intent.configuration.requestedBitrate
    }

    init(
        intent: PlaybackIntent,
        userSession: UserSession,
        reportQueue: MediaPlaybackReportQueue,
        resolveItem: ItemResolver? = nil
    ) {
        self.intent = intent
        self.userSession = userSession
        self.resolveItem = resolveItem
        self.queue = intent.queue
        self.progressReporter = MediaProgressReporter(userSession: userSession, reportQueue: reportQueue)

        progressReporter.mediaSession = self

        lifecycleObservation = core.statePublisher.sink { [weak self] state in
            guard let self else { return }

            switch state {
            case .playback where isBeginningPlayback:
                isBeginningPlayback = false
                reportPlaybackStarted()

            case .error where failureMessage != nil, .stopped:
                tearDown()

            default:
                break
            }
        }
    }

    isolated deinit {
        transferTask?.cancel()
        progressReporter.stop()
        player?.mediaSession = nil
        playbackItem?.mediaSession = nil
        player?.stop()
    }

    @discardableResult
    func attach(player: any MediaPlayer) -> Bool {
        guard state != .stopped else { return false }

        if let attached = self.player {
            return attached === player
        }

        guard player.mediaSession == nil else { return false }

        self.player = player
        localPlayer = player.playbackLocation == .local ? player : nil
        player.mediaSession = self
        resolve(intent)

        return true
    }

    @discardableResult
    func playNewItem(intent: PlaybackIntent) -> Task<Void, Never>? {
        guard state != .stopped else { return nil }
        guard player != nil else {
            self.intent = intent
            return nil
        }

        if let menuItem,
           let itemID = menuItem.baseItem.id,
           itemID == intent.item.id,
           let sourceID = intent.configuration.mediaSourceID,
           isChangingStream || can(.controlPlayback) {
            // A version choice resets that source's track indices and offsets, but does not
            // discard quality changes already requested for the same item.
            var nextIntent = currentIntent()
            guard sourceID != nextIntent.configuration.mediaSourceID else { return nil }

            nextIntent.configuration.selectMediaSource(id: sourceID)
            return replaceStream(with: nextIntent, replacing: menuItem)
        }

        var nextIntent = intent
        if let playbackItem = menuItem {
            nextIntent.configuration.continuation = MediaPlaybackContinuation(
                item: playbackItem.baseItem,
                source: playbackItem.mediaSource,
                audioStreamIndex: playbackItem.configuration.audioStreamIndex,
                subtitleStreamIndex: playbackItem.configuration.subtitleStreamIndex,
                configuration: userSession.userData.configuration
            )
        }

        handoffRecovery = nil
        return resolve(nextIntent)
    }

    /// Re-negotiate for each destination, retaining the local engine and desired transport state.
    @discardableResult
    func transfer(to destination: any MediaPlayer) -> Task<Void, Never>? {
        guard hasActivePlayback,
              let player,
              player !== destination,
              destination.mediaSession == nil else { return nil }

        let snapshot = currentIntent()
        handoffRecovery ?= (player, snapshot)
        if player.playbackLocation == .local {
            localPlayer = player
        }
        return resolve(snapshot, using: destination, kind: .handoff)
    }

    @discardableResult
    func returnToLocalPlayback() -> Task<Void, Never>? {
        guard can(.returnToLocalPlayback), let localPlayer else { return nil }

        let snapshot = handoffRecovery?.intent ?? currentIntent()
        handoffRecovery = nil
        return resolve(snapshot, using: localPlayer, kind: .handoff)
    }

    private func currentIntent() -> PlaybackIntent {
        guard !isChangingStream, let playbackItem else { return intent }

        var intent = playbackItem.resumingIntent(at: progressPosition)
        intent.queue = queue
        return intent
    }

    /// A single cancellable request owns installation. Superseded results cannot restart playback.
    @discardableResult
    private func resolve(
        _ intent: PlaybackIntent,
        using destination: any MediaPlayer? = nil,
        kind: StartupKind = .initial
    ) -> Task<Void, Never>? {
        guard let player, state != .stopped else { return nil }

        var intent = intent
        intent.queue = queue

        failureMessage = nil
        isBeginningPlayback = false
        core.cancelAll()
        playbackTransitions.reset()
        resolutionTask = nil
        stopStartupWatchdog()
        queueAdvanceTask = nil
        isAdvancingQueue = false

        let id = UUID()
        resolutionID = id
        resolutionError = nil
        commandError = nil
        startupKind = kind
        if !kind.isStreamChange {
            streamChange = nil
        }

        let hadItem = playbackItem != nil
        progressReporter.stop()
        discardUnstartedItem()
        playbackItem?.mediaSession = nil
        playbackItem = nil
        hasReportedPlayback = false

        resetPlayback(position: intent.configuration.startPosition(for: intent.item))
        if let destination {
            player.pause()
            player.mediaSession = nil
            playbackTransitions.stopPictureInPicture()
            let previousTransfer = transferTask
            transferID = UUID()
            // This barrier survives a superseding resolution or item change.
            transferTask = Task {
                let previousResult = await previousTransfer?.result
                defer { player.stop() }
                try await player.stopForTransfer()
                if case let .failure(error)? = previousResult {
                    throw error
                }
            }
            self.player = destination
            destination.mediaSession = self
        } else if hadItem {
            // No old stream (even a not-yet-ready one) may survive a superseding request.
            player.stop()
        }
        let destinationPlayer = destination ?? player
        self.intent = intent
        startStartupWatchdog(id: id, timeout: startupTimeout)

        let core = core
        let task = Task { [weak self] in
            guard self?.resolutionID == id, self?.state != .stopped else { return }

            // Await the macro's committed preparing state before loading the engine.
            // The manager binds Now Playing/audio before load can start producing audio.
            try? await core.send(\._resolve, (intent: intent, id: id))

            guard !Task.isCancelled, let self, resolutionID == id, state == .preparing else { return }

            // Run failure recovery after the macro has released the resolution transition.
            if let error = resolutionError {
                resolutionError = nil
                fail(error)
                return
            }

            guard let item = playbackItem else { return }

            destinationPlayer.load(item)

            guard resolutionID == id, state == .preparing, playbackItem === item else { return }

            destinationPlayer.setRate(effectiveRate)

            guard resolutionID == id, state == .preparing, playbackItem === item else { return }

            resolutionTask = nil

            if playbackState.isReady {
                beginPlayback()
            }
        }

        resolutionTask = task.asAnyCancellable()

        return task
    }

    @Function(\Action.Cases._resolve)
    private func performResolve(intent: PlaybackIntent, id: UUID) async {
        guard let player, resolutionID == id, state != .stopped else { return }

        do {
            try Task.checkCancellation()
            let transferID = transferID
            if let transferTask {
                do {
                    try await transferTask.value
                } catch {
                    guard !Task.isCancelled, resolutionID == id, state != .stopped else { return }

                    playbackRequestStatus = .paused
                    commandError = L10n.unableToStopRemotePlayback
                }
            }
            try Task.checkCancellation()
            guard resolutionID == id, state != .stopped else { return }

            if self.transferID == transferID {
                transferTask = nil
            }
            let resolvedIntent = if startupKind.isStreamChange {
                intent
            } else {
                try await queue?.resolve(intent, userSession: userSession) ?? intent
            }
            try Task.checkCancellation()
            guard resolutionID == id, state != .stopped else { return }

            self.intent = resolvedIntent
            let item = if let resolveItem {
                try await resolveItem(resolvedIntent, player.playbackProfile, userSession)
            } else {
                try await MediaPlayerItemResolver.resolve(
                    resolvedIntent,
                    for: player.playbackProfile,
                    userSession: userSession,
                    bitrateCache: bitrateCache
                )
            }
            guard !Task.isCancelled, resolutionID == id, state != .stopped else {
                await MediaProgressReporter.discard(item, session: userSession)
                return
            }

            startupWindow?.recordProgress()
            timeline.reset(position: item.configuration.startPosition(for: item.baseItem))
            publishTimeline()

            playbackItem = item
            self.intent.configuration = item.configuration
            item.mediaSession = self

            observeSessionIfNeeded()
        } catch {
            guard resolutionID == id, !Task.isCancelled, state != .stopped else { return }

            // The caller handles this after StateCore commits .preparing.
            resolutionError = error
        }
    }

    func stop() {
        guard state != .stopped else { return }

        cancel()
    }

    func playerDidFail(_ error: Error, from player: any MediaPlayer) {
        guard self.player === player, playbackItem != nil, state == .preparing || state == .playback else { return }

        fail(error)
    }

    private func fail(_ error: Error) {
        guard state != .stopped, failureMessage == nil else { return }

        let diagnostic = error as NSError
        logger.error("Playback failed (domain: \(diagnostic.domain), code: \(diagnostic.code))")

        if startupKind == .replacement, !hasReportedPlayback, let streamChange {
            var previous = streamChange.previous
            // Don't immediately reapply a failed automatic selection when the restored item activates.
            if previous.configuration.followsSystemAudioPreferences,
               intent.configuration.followsSystemAudioPreferences,
               previous.configuration.audioStreamIndex != intent.configuration.audioStreamIndex {
                previous.configuration.selectTracks(audio: previous.configuration.audioStreamIndex)
            }
            if previous.configuration.followsSystemCaptionPreferences,
               intent.configuration.followsSystemCaptionPreferences,
               previous.configuration.subtitleStreamIndex != intent.configuration.subtitleStreamIndex {
                previous.configuration.selectTracks(subtitle: previous.configuration.subtitleStreamIndex ?? -1)
            }
            resolve(previous, kind: .rollback)
            commandError = L10n.playbackStreamChangeFailed
            return
        }
        if let recovery = handoffRecovery {
            handoffRecovery = nil
            resolve(recovery.intent, using: recovery.player, kind: .handoff)
            commandError = L10n.unableToTransferPlayback
            return
        }
        if can(.returnToLocalPlayback) {
            returnToLocalPlayback()
            commandError = L10n.remotePlaybackFailed
            return
        }
        if error is StartupError, startupKind == .initial, usesBurnedInSubtitle {
            var retryIntent = intent
            retryIntent.configuration.selectTracks(subtitle: -1, secondary: -1)
            resolve(retryIntent, kind: .withoutSubtitles)
            commandError = L10n.playbackRetriedWithoutSubtitles
            return
        }
        if can(.controlPlayback) {
            intent = currentIntent()
            intent.configuration.startSeconds = observedSeconds
        }

        let message: String = if startupKind == .rollback {
            L10n.playbackStreamRestoreFailed
        } else if error is StartupError {
            L10n.playbackStartTimedOut
        } else if (error as? URLError)?.code == .timedOut {
            L10n.networkTimedOut
        } else {
            L10n.unableToLoadThisItem
        }
        core.cancelAll()
        failureMessage = message
        core.send(\.error, ErrorMessage(message))
    }

    private var usesBurnedInSubtitle: Bool {
        if let playbackItem {
            guard let index = playbackItem.selectedSubtitleStreamIndex, index >= 0 else { return false }

            return playbackItem.subtitleStreams.contains { $0.index == index && $0.deliveryMethod == .encode }
        }

        // Before negotiation finishes, use the requested track and profile. If the codec is also
        // supported without burn-in, wait for the server to confirm the actual delivery method.
        guard let player, let source = intent.mediaSource else { return false }

        var configuration = intent.configuration
        configuration.prepare(for: intent.item, source: source, profile: player.playbackProfile)
        guard let index = configuration.subtitleStreamIndex,
              index >= 0,
              let stream = source.mediaStreams?.first(where: { $0.type == .subtitle && $0.index == index }) else { return false }

        if stream.deliveryMethod == .encode || configuration.forceSubtitleBurnIn || player.playbackProfile.requiresHLS {
            return true
        }

        let profile = player.playbackProfile.deviceProfile(
            configuration: configuration,
            maxBitrate: configuration.requestedBitrate.rawValue,
            mediaSource: source
        )
        let profiles = profile.subtitleProfiles?.filter { $0.format == stream.codec } ?? []
        return profiles.isNotEmpty && profiles.allSatisfy { $0.method == .encode }
    }

    /// First loads need extra time to negotiate and start a cold server transcode. Replacements
    /// already have a known-good stream to fall back to. Progress buys time up to a hard cap.
    private var startupTimeout: Duration {
        startupKind.isStreamChange ? .seconds(25) : .seconds(75)
    }

    private func startStartupWatchdog(id: UUID, timeout: Duration) {
        startupWindow = StartupWindow(timeout: timeout)
        startupWatchdog = Task { [weak self] in
            while let deadline = self?.startupWindow?.deadline {
                do {
                    try await Task.sleep(until: deadline, clock: .continuous)
                } catch {
                    return
                }

                guard let self, resolutionID == id, !Task.isCancelled, !hasReportedPlayback else { return }

                if let deadline = startupWindow?.deadline, .now >= deadline {
                    fail(StartupError.timedOut)
                    return
                }
            }
        }
        .asAnyCancellable()
    }

    private func stopStartupWatchdog() {
        startupWatchdog = nil
        startupWindow = nil
    }

    private func tearDown() {
        stopStartupWatchdog()
        isBeginningPlayback = false
        streamChange = nil
        resolutionError = nil
        handoffRecovery = nil
        transferTask?.cancel()
        transferTask = nil
        resolutionID = UUID()
        resolutionTask = nil
        queueAdvanceTask = nil
        isAdvancingQueue = false
        playbackTransitions.reset()

        progressReporter.stop()
        discardUnstartedItem()
        hasReportedPlayback = false

        resetPlayback()
        player?.stop()

        sessionObservation = nil
        playbackItem?.mediaSession = nil
        playbackItem = nil

        if state == .stopped {
            player?.mediaSession = nil
            player = nil
            localPlayer = nil
        }
    }

    func ended(from player: any MediaPlayer) {
        guard self.player === player,
              playbackItem != nil,
              state == .preparing || state == .playback,
              !isSeeking,
              !item.isLiveStream else { return }
        guard let queue, userSession.isAutoPlayEnabled else {
            stop()
            return
        }

        // The player reports a pause when the item reaches its end; autoplay should continue playing.
        playbackRequestStatus = .playing

        if let next = queue.nextItem {
            playNewItem(intent: next)
            return
        }

        guard queueAdvanceTask == nil else { return }

        endSpeedBoost()
        isAdvancingQueue = true
        let id = resolutionID
        queueAdvanceTask = Task { [weak self] in
            do {
                let next = try await queue.next()
                guard !Task.isCancelled, let self, resolutionID == id, state != .stopped else { return }

                if let next, userSession.isAutoPlayEnabled {
                    playNewItem(intent: next)
                } else {
                    stop()
                }
            } catch {
                guard !Task.isCancelled, let self, resolutionID == id, state != .stopped else { return }

                fail(error)
            }
        }
        .asAnyCancellable()
    }

    func setPlaybackRequestStatus(status: PlaybackRequestStatus) {
        guard state != .stopped, state != .error else { return }

        playbackRequestStatus = status

        guard playbackItem != nil, state == .preparing || state == .playback else { return }

        switch status {
        case .playing:
            player?.play()
        case .paused:
            player?.pause()
        }
    }

    func togglePlayPause() {
        guard can(.controlPlayback) else { return }

        setPlaybackRequestStatus(status: playbackRequestStatus == .playing ? .paused : .playing)
    }

    func beginRewind(_ rate: Double) -> Bool {
        guard can(.rewind), rate.isFinite, rate > 0 else { return false }

        rewindRate = rate
        player?.pause()
        return true
    }

    func endRewind() {
        guard isRewinding else { return }

        rewindRate = nil
        if playbackRequestStatus == .playing, can(.controlPlayback) {
            player?.play()
        }
    }

    func retry() {
        guard state == .error else { return }

        resolve(intent)
    }

    /// Native controls (such as AVKit PiP) can change the desired transport state.
    func playerDidRequestPlayback(_ status: PlaybackRequestStatus, from player: any MediaPlayer) {
        guard self.player === player, can(.controlPlayback), !isRewinding else { return }

        playbackRequestStatus = status
    }

    func playerDidUpdate(_ snapshot: PlaybackState, from player: any MediaPlayer) {
        guard self.player === player, playbackItem != nil, state == .preparing || state == .playback else { return }

        if state == .preparing, !snapshot.isReady, var window = startupWindow {
            let learnedDuration = !window.sawDuration && (snapshot.duration ?? .zero) > .zero
            let becameSeekable = !window.sawSeekability && snapshot.isSeekable
            if learnedDuration || becameSeekable {
                window.sawDuration = window.sawDuration || learnedDuration
                window.sawSeekability = window.sawSeekability || becameSeekable
                window.recordProgress()
                startupWindow = window
            }
        }

        if playbackState != snapshot {
            playbackState = snapshot
            if !can(.boostPlaybackSpeed) {
                endSpeedBoost()
            }
        }

        if state == .preparing, snapshot.isReady, resolutionTask == nil {
            beginPlayback()
        }
    }

    private func beginPlayback() {
        guard !isBeginningPlayback, !hasReportedPlayback else { return }

        isBeginningPlayback = true
        _beginPlayback(id: resolutionID)
    }

    @Function(\Action.Cases._beginPlayback)
    private func validateReadiness(id: UUID) throws {
        guard resolutionID == id, playbackState.isReady, playbackItem != nil else {
            isBeginningPlayback = false
            throw CancellationError()
        }
    }

    private func reportPlaybackStarted() {
        guard !hasReportedPlayback, let playbackItem else { return }

        stopStartupWatchdog()
        streamChange = nil
        handoffRecovery = nil
        hasReportedPlayback = true
        progressReporter.start(playbackItem)
        playbackItem.activate()
    }

    private func observeSessionIfNeeded() {
        guard sessionObservation == nil else { return }

        sessionObservation = queue?.observe(self)
    }

    func playerDidUpdatePosition(_ position: Duration, from player: any MediaPlayer) {
        guard self.player === player, playbackItem != nil, state == .preparing || state == .playback else { return }

        // An unready replacement can publish a provisional clock before its initial seek.
        guard !isChangingStream || playbackState.isReady else { return }

        // A provisional zero must not replace a nonzero resume position. Allow an actual
        // seek to zero through the seek completion path below.
        guard acceptsInitialPosition || position > .zero || observedSeconds == .zero else { return }

        acceptsInitialPosition = true

        if position > .zero, state == .playback {
            hasPlaybackPosition = true
        }

        timeline.observe(position)
        publishTimeline()
        playbackEventSubject.send(.positionChanged)
    }

    @discardableResult
    func seek(to position: Duration) -> Bool {
        requestSeek(to: position, isJump: false)
    }

    @discardableResult
    func seek(by offset: Duration) -> Bool {
        requestSeek(to: seconds + offset, isJump: true)
    }

    private func requestSeek(to position: Duration, isJump: Bool) -> Bool {
        guard can(.seek) else { return false }

        let origin = seconds
        let previousRequest = timeline.pending?.id

        timeline.requestSeek(to: position, duration: duration, isJump: isJump)

        if let request = timeline.pending, request.id != previousRequest {
            hasPlaybackPosition = true
            endSpeedBoost()
            playbackEventSubject.send(.seekRequested(request, origin: origin))
        }

        commandError = nil
        publishTimeline()
        scheduleSeek()

        return true
    }

    private func scheduleSeek() {
        guard timeline.inFlight == nil, let player else { return }

        seekDispatchTask = Task { [weak self] in
            // Coalesce bursts without delaying the UI's response to each tap.
            do {
                try await Task.sleep(for: .milliseconds(80))
            } catch {
                return
            }

            guard let self, let request = timeline.beginSeek() else { return }
            guard can(.seek) else {
                playerDidCompleteSeek(request, position: nil, from: player)
                return
            }

            seekTimeoutTask = Task { [weak self] in
                do {
                    try await Task.sleep(for: .seconds(8))
                } catch {
                    return
                }

                guard let self, timeline.inFlight?.id == request.id else { return }

                player.cancelSeek()
                playerDidCompleteSeek(request, position: nil, from: player)
            }
            .asAnyCancellable()

            player.seek(request)
        }
        .asAnyCancellable()
    }

    func playerDidCompleteSeek(_ request: PlaybackTimeline.Seek, position: Duration?, from player: any MediaPlayer) {
        guard self.player === player,
              timeline.completeSeek(request.id, position: position) else { return }

        seekTimeoutTask = nil
        if position != nil {
            acceptsInitialPosition = true
        }

        if position == nil, timeline.pending == nil {
            commandError = L10n.unableToSeek
        }

        publishTimeline()

        playbackEventSubject.send(.seekCompleted(request, position: position, hasPendingSeek: timeline.pending != nil))

        if timeline.pending != nil {
            scheduleSeek()
        }
    }

    private func publishTimeline() {
        if seconds != timeline.displayed {
            seconds = timeline.displayed
        }

        if observedSeconds != timeline.observed {
            observedSeconds = timeline.observed
        }

        if isSeeking != (timeline.pending != nil) {
            isSeeking = timeline.pending != nil
        }
    }

    private func resetPlayback(position: Duration = .zero) {
        speedBoostRate = nil
        rewindRate = nil
        seekDispatchTask = nil
        seekTimeoutTask = nil
        player?.cancelSeek()

        hasPlaybackPosition = false
        acceptsInitialPosition = false
        timeline.reset(position: position)
        playbackState = PlaybackState()
        publishTimeline()
    }

    private func discardUnstartedItem() {
        guard !hasReportedPlayback, let playbackItem else { return }

        let session = userSession

        Task {
            await MediaProgressReporter.discard(playbackItem, session: session)
        }
    }

    func selectTracks(audio: Int? = nil, subtitle: Int? = nil) {
        guard audio != nil || subtitle != nil, let menuItem else { return }
        guard isChangingStream else {
            menuItem.selectTracks(audio: audio, subtitle: subtitle)
            return
        }
        guard audio == nil || menuItem.audioStreams.contains(where: { $0.index == audio }),
              subtitle == nil || subtitle == -1 || menuItem.subtitleStreams.contains(where: { $0.index == subtitle })
        else { return }

        var intent = currentIntent()
        // The last installed menu's Jellyfin indices only identify tracks on that source.
        guard intent.configuration.mediaSourceID == menuItem.configuration.mediaSourceID,
              (audio != nil && audio != intent.configuration.audioStreamIndex)
              || (subtitle != nil && subtitle != intent.configuration.subtitleStreamIndex) else { return }

        intent.configuration.selectTracks(audio: audio, subtitle: subtitle)
        replaceStream(with: intent, replacing: menuItem)
    }

    func setBitrate(bitrate: PlaybackBitrate) {
        guard let menuItem, isChangingStream || can(.controlPlayback) else { return }

        var intent = currentIntent()
        guard intent.configuration.requestedBitrate != bitrate else { return }

        intent.configuration.requestedBitrate = bitrate
        replaceStream(with: intent, replacing: menuItem)
    }

    func setResolution(resolution: PlaybackResolution) {
        guard let menuItem, isChangingStream || can(.controlPlayback) else { return }

        var intent = currentIntent()
        guard intent.configuration.maxResolution != resolution else { return }

        intent.configuration.maxResolution = resolution
        replaceStream(with: intent, replacing: menuItem)
    }

    /// An item requests a new stream; the installed item's configuration remains unchanged.
    func reload(_ item: MediaPlayerItem, configuration: MediaPlaybackConfiguration) {
        guard !isChangingStream, playbackItem === item, can(.controlPlayback) else { return }

        var intent = item.resumingIntent(at: progressPosition)
        intent.configuration = configuration
        replaceStream(with: intent, replacing: item)
    }

    @discardableResult
    private func replaceStream(with intent: PlaybackIntent, replacing item: MediaPlayerItem) -> Task<Void, Never>? {
        if streamChange == nil {
            streamChange = StreamChange(item: item, previous: item.resumingIntent(at: progressPosition))
        }

        // A chain of changes all resume from the last working stream, not the candidate's clock.
        var intent = intent
        intent.configuration.startSeconds = streamChange?.previous.configuration.startSeconds
        handoffRecovery = nil
        return resolve(intent, kind: .replacement)
    }
}

extension MediaSession {

    func sceneDidEnterBackground() {
        playbackTransitions.sceneDidEnterBackground()
    }

    func cancelBackgroundPause() {
        playbackTransitions.cancelBackgroundPause()
    }

    func startPictureInPicture() {
        playbackTransitions.startPictureInPicture()
    }

    func stopPictureInPicture() {
        playbackTransitions.stopPictureInPicture()
    }
}
