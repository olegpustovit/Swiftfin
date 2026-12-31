//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import AVFoundation
import AVKit
import Combine
import Foundation
@preconcurrency import JellyfinAPI
import SwiftUI

@MainActor
@Observable
final class AVMediaPlayer: NSObject, MediaPlayer, MediaPlayerMetadataProviding {

    var allowsAutomaticPiP = false {
        didSet {}
    }

    let externalSubtitles = ExternalSubtitlePresentation()
    var usesSystemInterface = false

    let displayTitle = MediaPlayerType.avPlayer.displayTitle
    /// When a system playback interface (`AVPlayerViewController`) drives the player directly,
    /// play/pause changes made by that interface must be reported back to the media session.
    @ObservationIgnored
    var forwardsPlaybackRequests = false
    private(set) var isPiPActive: Bool = false
    private(set) var isPiPAvailable: Bool = false
    private(set) var isPiPTransitioning = false
    let playbackProfile = PlaybackProfile.local(.avPlayer)
    let player: AVPlayer
    let playerLayer: AVPlayerLayer
    private(set) var subtitleCues: Set<SubtitleCue> = []
    private(set) var videoState = VideoPlaybackState()

    @ObservationIgnored
    private var cachedAudioGroup: AVMediaSelectionGroup?
    @ObservationIgnored
    private var cachedSubtitleGroup: AVMediaSelectionGroup?

    @ObservationIgnored
    private weak var displayManager: AVDisplayManager? {
        didSet {
            observeDisplayModeSwitch()
            Task { [weak self] in await self?.updatePreferredDisplayCriteria() }
        }
    }

    @ObservationIgnored
    private var displayModeSwitchObserver: NSKeyValueObservation?

    @ObservationIgnored
    private weak var loadedItem: MediaPlayerItem?
    @ObservationIgnored
    private var generation = 0
    @ObservationIgnored
    private var isReady = false
    @ObservationIgnored
    weak var mediaSession: MediaSession?
    @ObservationIgnored
    private var pendingPlaybackStatus: MediaSession.PlaybackRequestStatus?
    @ObservationIgnored
    private var pendingSeek: PlaybackTimeline.Seek?
    @ObservationIgnored
    private var pipAvailableObserver: NSKeyValueObservation?
    @ObservationIgnored
    private var pipController: AVPictureInPictureController?
    @ObservationIgnored
    private var playbackObservations: Set<AnyCancellable> = []
    @ObservationIgnored
    private var preparationTask: AnyCancellable?
    @ObservationIgnored
    private var subtitleOutput: AVPlayerItemLegibleOutput?
    @ObservationIgnored
    private var hasFailedPreparation = false
    @ObservationIgnored
    private var initialSeekPending = false
    @ObservationIgnored
    private var selectedExternalSubtitle: Int?
    @ObservationIgnored
    private var sidecarTracks: [Int: WebVTT] = [:]
    @ObservationIgnored
    private var sidecarLoad: (index: Int, id: UUID, task: Task<Bool, Never>)?
    @ObservationIgnored
    private var visibleCues: [Int] = []
    @ObservationIgnored
    private var subtitleSession: URLSession?

    #if DEBUG
    var subtitleDiagnostics: [String: Any] {
        guard let group = cachedSubtitleGroup else { return ["options": []] }

        return [
            "options": group.options.map { "\($0.displayName) [\($0.extendedLanguageTag ?? "?")]" },
            "selected": player.currentItem?.currentMediaSelection.selectedMediaOption(in: group)?.displayName ?? "off",
            "requested": loadedItem?.effectiveSubtitleStreamIndex ?? -1,
            "mapped": loadedItem?.indexMap.playerIndex(for: loadedItem?.effectiveSubtitleStreamIndex) ?? -1,
        ]
    }
    #endif

    override init() {
        player = AVPlayer()
        playerLayer = AVPlayerLayer(player: player)

        super.init()

        player.appliesMediaSelectionCriteriaAutomatically = false
        player.allowsExternalPlayback = true
    }

    isolated deinit {
        stop()
        subtitleSession?.invalidateAndCancel()
    }

    func load(_ item: MediaPlayerItem) {
        stop()
        loadedItem = item

        let playerItem = AVPlayerItem(url: item.url)

        let output = AVPlayerItemLegibleOutput()
        output.suppressesPlayerRendering = false
        output.setDelegate(self, queue: .main)
        playerItem.add(output)
        subtitleOutput = output

        playerItem.externalMetadata = item.baseItem.avMetadata
        setInitialPosition(of: playerItem, item: item, generation: generation)
        player.replaceCurrentItem(with: playerItem)
        observePlayback(of: playerItem, item: item, generation: generation)

        setupPiP()

        observeDisplayModeSwitch()
    }

    func updateMetadata(for item: MediaPlayerItem, artwork: UIImage?) {
        guard loadedItem === item, let playerItem = player.currentItem else { return }

        playerItem.externalMetadata = item.baseItem.nowPlayableStaticMetadata().avMetadata(artwork: artwork)
    }

    func play() {
        guard isReady else { return }

        pendingPlaybackStatus = .playing
        let rate = Float(mediaSession?.effectiveRate ?? 1)
        // System playback controls resume at `defaultRate`.
        player.defaultRate = rate
        player.rate = rate
    }

    func pause() {
        pendingPlaybackStatus = .paused
        player.pause()
    }

    func stop() {
        loadedItem = nil
        generation &+= 1

        subtitleOutput?.setDelegate(nil, queue: nil)

        if let subtitleOutput {
            player.currentItem?.remove(subtitleOutput)
        }

        subtitleOutput = nil
        selectExternalSubtitle(nil)
        sidecarTracks.removeAll()

        hasFailedPreparation = false
        initialSeekPending = false
        isReady = false
        preparationTask = nil
        cancelSeek()
        pendingPlaybackStatus = nil

        playbackObservations.removeAll()
        cachedAudioGroup = nil
        cachedSubtitleGroup = nil

        teardownPiP()
        player.pause()
        player.replaceCurrentItem(with: nil)

        videoState = VideoPlaybackState()

        displayModeSwitchObserver = nil
        displayManager?.preferredDisplayCriteria = nil
    }

    func setRate(_ rate: Double) {
        player.defaultRate = Float(rate)

        guard isReady, player.rate != 0 else { return }

        player.rate = Float(rate)
    }

    func seek(_ request: PlaybackTimeline.Seek) {
        guard isReady, let playerItem = player.currentItem else {
            mediaSession?.playerDidCompleteSeek(request, position: nil, from: self)
            return
        }

        pendingSeek = request

        let generation = generation

        player.seek(
            to: CMTime(seconds: request.target.seconds, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        ) { [weak self] finished in
            Task { @MainActor [weak self] in
                guard let self, isCurrent(playerItem, generation: generation), pendingSeek?.id == request.id else { return }

                pendingSeek = nil

                let time = player.currentTime()

                updateExternalSubtitleCues()
                mediaSession?.playerDidCompleteSeek(
                    request,
                    position: finished && time.isNumeric ? .seconds(time.seconds) : nil,
                    from: self
                )

                updatePlaybackState()
            }
        }

        updatePlaybackState()
    }

    func cancelSeek() {
        pendingSeek = nil
        // User seeks must not interrupt the resume seek while the item prepares.
        if !initialSeekPending {
            player.currentItem?.cancelPendingSeeks()
        }
    }

    func setStream(_ stream: MediaStream) {
        let group: AVMediaSelectionGroup?

        switch stream.type {
        case .audio:
            group = cachedAudioGroup

        case .subtitle:
            if stream.isSidecarSubtitle {
                if let item = player.currentItem, let group = cachedSubtitleGroup {
                    item.select(nil, in: group)
                }
                selectExternalSubtitle(stream)
                return
            }
            selectExternalSubtitle(nil)
            group = cachedSubtitleGroup

        default:
            return
        }

        guard let item = player.currentItem, let group else { return }

        let selected = item.currentMediaSelection.selectedMediaOption(in: group)
        if let index = stream.index, let option = group.options[safe: index] {
            if selected != option {
                item.select(option, in: group)
            }
        } else if stream.type == .subtitle, selected != nil {
            item.select(nil, in: group)
        }
    }

    private func isCurrent(_ playerItem: AVPlayerItem, generation: Int) -> Bool {
        self.generation == generation && player.currentItem === playerItem
    }
}

// MARK: - Playback observation

extension AVMediaPlayer {

    private func observePlayback(of playerItem: AVPlayerItem, item: MediaPlayerItem, generation: Int) {
        let subtitleObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 30),
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isCurrent(playerItem, generation: generation) else { return }

                self.updateExternalSubtitleCues()
            }
        }

        AnyCancellable { [player] in player.removeTimeObserver(subtitleObserver) }
            .store(in: &playbackObservations)

        // The native interface can seek directly, including while paused.
        NotificationCenter.default
            .publisher(for: .AVPlayerItemTimeJumped, object: playerItem)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.isCurrent(playerItem, generation: generation) else { return }

                    self.updateExternalSubtitleCues()
                }
            }
            .store(in: &playbackObservations)

        let timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 1, preferredTimescale: 1000),
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isCurrent(playerItem, generation: generation), self.isReady else { return }

                let time = self.player.currentTime()

                if time.isNumeric {
                    self.mediaSession?.playerDidUpdatePosition(.seconds(time.seconds), from: self)
                }

                self.updatePlaybackState()
            }
        }

        AnyCancellable { [player] in player.removeTimeObserver(timeObserver) }
            .store(in: &playbackObservations)

        player.publisher(for: \.timeControlStatus, options: [.new])
            .sink { [weak self] status in
                Task { @MainActor [weak self] in
                    guard let self, self.isCurrent(playerItem, generation: generation) else { return }

                    self.updateExternalSubtitleCues()
                    self.updatePlaybackState()

                    guard self.isReady, self.player.timeControlStatus == status else { return }

                    let observed: MediaSession.PlaybackRequestStatus

                    switch status {
                    case .playing:
                        observed = .playing
                    case .paused:
                        observed = .paused
                    default:
                        return
                    }

                    guard self.pendingSeek == nil,
                          self.pendingPlaybackStatus == nil || self.pendingPlaybackStatus == observed else { return }

                    self.pendingPlaybackStatus = nil

                    if self.forwardsPlaybackRequests || self.isPiPActive || self.player.isExternalPlaybackActive {
                        self.mediaSession?.playerDidRequestPlayback(observed, from: self)
                    }
                }
            }

            .store(in: &playbackObservations)

        let updateState: @Sendable () -> Void = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, isCurrent(playerItem, generation: generation) else { return }

                updatePlaybackState()
            }
        }

        playerItem.publisher(for: \.seekableTimeRanges, options: [.initial, .new])
            .sink { _ in updateState() }
            .store(in: &playbackObservations)

        playerItem.publisher(for: \.duration, options: [.new])
            .sink { _ in updateState() }
            .store(in: &playbackObservations)

        player.publisher(for: \.reasonForWaitingToPlay, options: [.new])
            .sink { _ in updateState() }
            .store(in: &playbackObservations)

        playerItem.publisher(for: \.presentationSize, options: [.initial, .new])
            .sink { [weak self] size in
                Task { @MainActor [weak self] in
                    guard let self, self.isCurrent(playerItem, generation: generation) else { return }

                    if self.videoState.videoSize != size {
                        self.videoState.videoSize = size
                    }
                }
            }

            .store(in: &playbackObservations)

        NotificationCenter.default
            .publisher(for: .AVPlayerItemFailedToPlayToEndTime, object: playerItem)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                MainActor.assumeIsolated {
                    guard let self, self.isCurrent(playerItem, generation: generation) else { return }

                    let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                    self.mediaSession?.playerDidFail(
                        error ?? ErrorMessage(L10n.unknownError),
                        from: self
                    )
                }
            }
            .store(in: &playbackObservations)

        NotificationCenter.default
            .publisher(for: .AVPlayerItemDidPlayToEndTime, object: playerItem)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.isCurrent(playerItem, generation: generation), !item.baseItem.isLiveStream else { return }

                    if let runtime = item.baseItem.runtime {
                        self.mediaSession?.playerDidUpdatePosition(runtime, from: self)
                    } else if playerItem.duration.isNumeric {
                        self.mediaSession?.playerDidUpdatePosition(.seconds(playerItem.duration.seconds), from: self)
                    }

                    self.mediaSession?.ended(from: self)
                }
            }

            .store(in: &playbackObservations)

        playerItem.publisher(for: \.status, options: [.initial, .new])
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isCurrent(playerItem, generation: generation) else { return }

                    switch playerItem.status {
                    case .failed:
                        self.failPreparation(
                            playerItem.error ?? self.player.error ?? ErrorMessage(L10n.unableToLoadThisItem),
                            playerItem: playerItem
                        )

                    case .readyToPlay:
                        self.prepareWhenReady(playerItem, item: item, generation: generation)

                    default:
                        break
                    }
                }
            }
            .store(in: &playbackObservations)
    }

    private func setInitialPosition(of playerItem: AVPlayerItem, item: MediaPlayerItem, generation: Int) {
        guard !item.baseItem.isLiveStream, let start = item.baseItem.startSeconds, start > .zero else { return }

        initialSeekPending = true
        // Queue the seek on the unattached item so the first media request targets the resume position.
        playerItem.seek(
            to: CMTime(seconds: start.seconds, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        ) { [weak self, weak playerItem, weak item] finished in
            Task { @MainActor [weak self, weak playerItem, weak item] in
                guard let playerItem, let item else { return }

                self?.completeInitialSeek(finished, playerItem: playerItem, item: item, generation: generation)
            }
        }
    }

    private func completeInitialSeek(_ finished: Bool, playerItem: AVPlayerItem, item: MediaPlayerItem, generation: Int) {
        guard isCurrent(playerItem, generation: generation), initialSeekPending else { return }

        initialSeekPending = false
        guard finished else {
            failPreparation(playerItem.error ?? player.error ?? ErrorMessage(L10n.unableToSeek), playerItem: playerItem)
            return
        }

        prepareWhenReady(playerItem, item: item, generation: generation)
    }

    private func failPreparation(_ error: Error, playerItem: AVPlayerItem) {
        guard !hasFailedPreparation else { return }

        hasFailedPreparation = true
        preparationTask = nil
        initialSeekPending = false
        playerItem.cancelPendingSeeks()
        mediaSession?.playerDidFail(error, from: self)
    }

    private func prepareWhenReady(_ playerItem: AVPlayerItem, item: MediaPlayerItem, generation: Int) {
        guard preparationTask == nil, !hasFailedPreparation, !initialSeekPending, playerItem.status == .readyToPlay else { return }

        preparationTask = Task { [weak self] in
            await self?.prepare(playerItem, item: item, generation: generation)
        }
        .asAnyCancellable()
    }

    private func prepare(_ playerItem: AVPlayerItem, item: MediaPlayerItem, generation: Int) async {
        let audioGroup = try? await playerItem.asset.loadMediaSelectionGroup(for: .audible)
        let isHLS = item.isHLS || item.mediaSource.transcodingURL != nil
        let subtitleGroup = isHLS ? nil : try? await playerItem.asset.loadMediaSelectionGroup(for: .legible)
        guard !Task.isCancelled, isCurrent(playerItem, generation: generation) else { return }

        cachedAudioGroup = audioGroup
        cachedSubtitleGroup = subtitleGroup

        var indexMap = MediaTrackIndexMap()
        if isHLS {
            // Jellyfin puts only the requested audio into this HLS stream. Changes renegotiate it.
            if let index = item.selectedAudioStreamIndex, audioGroup?.options.count == 1 {
                indexMap.setPlayerIndex(0, for: index)
            }
        } else {
            if let group = audioGroup {
                let audioStreams = item.audioStreams.filter { $0.isExternal != true }

                for stream in audioStreams {
                    guard let index = stream.index,
                          let option = selectionOption(matching: index, in: group, from: audioStreams),
                          let playerIndex = group.options.firstIndex(of: option) else { continue }

                    indexMap.setPlayerIndex(playerIndex, for: index)
                }
            }

            // Standalone sidecars always select by server identity. Only map natively embedded
            // captions when the asset exposes the same number of advertised embedded tracks.
            let embedded = item.subtitleStreams.filter { $0.deliveryMethod == .embed && $0.isExternal != true }
            if let subtitleGroup, subtitleGroup.options.count == embedded.count {
                for (playerIndex, stream) in embedded.enumerated() {
                    if let index = stream.index {
                        indexMap.setPlayerIndex(playerIndex, for: index)
                    }
                }
            }
        }

        item.setTrackIndexes(indexMap)

        await updatePreferredDisplayCriteria()

        guard !Task.isCancelled, isCurrent(playerItem, generation: generation) else { return }

        isReady = true
        let time = player.currentTime()

        if time.isNumeric {
            mediaSession?.playerDidUpdatePosition(.seconds(time.seconds), from: self)
        }

        updateExternalSubtitleCues()
        updatePlaybackState()

        if mediaSession?.playbackRequestStatus == .playing {
            play()
        } else if forwardsPlaybackRequests, player.timeControlStatus == .playing {
            // A system interface started playback while the item was still preparing.
            mediaSession?.playerDidRequestPlayback(.playing, from: self)
        }
    }

    private func selectionOption(
        matching index: Int,
        in group: AVMediaSelectionGroup,
        from streams: [MediaStream]
    ) -> AVMediaSelectionOption? {
        guard streams.contains(where: { $0.index == index }) else { return nil }

        if streams.count == group.options.count,
           let position = streams.firstIndex(where: { $0.index == index }) {
            return group.options[position]
        }

        if streams.count == 1, group.options.count == 1 {
            return group.options.first
        }

        if let stream = streams.first(where: { $0.index == index }), let language = stream.language {
            let options = stream.type == .subtitle ? group.options.filter {
                $0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) == (stream.isForced == true)
            } : group.options

            return AVMediaSelectionGroup.mediaSelectionOptions(
                from: options,
                filteredAndSortedAccordingToPreferredLanguages: [language]
            )
            .first
        }

        return nil
    }

    private func updatePlaybackState() {
        guard let item = player.currentItem else { return }

        let duration: Duration? = item.duration.isNumeric && item.duration.seconds > 0 ? .seconds(item.duration.seconds) : nil

        var snapshot = PlaybackState(
            isReady: isReady,
            isPlaying: player.timeControlStatus == .playing,
            isSeekable: duration != nil || item.seekableTimeRanges.isNotEmpty,
            isSeeking: pendingSeek != nil,
            duration: duration,
            isBuffering: player.timeControlStatus == .waitingToPlayAtSpecifiedRate &&
                (player.reasonForWaitingToPlay == .toMinimizeStalls || player.reasonForWaitingToPlay == .evaluatingBufferingRate)
        )

        snapshot.isWaitingForDisplay = displayManager?.isDisplayModeSwitchInProgress == true

        mediaSession?.playerDidUpdate(snapshot, from: self)
    }
}

// MARK: - Picture in picture

extension AVMediaPlayer: MediaPlayerPictureInPictureProviding {

    private func setupPiP() {
        guard !usesSystemInterface,
              player.currentItem != nil,
              pipController == nil,
              AVPictureInPictureController.isPictureInPictureSupported() else { return }

        let controller = AVPictureInPictureController(playerLayer: playerLayer)
        pipController = controller
        controller?.delegate = self
        controller?.requiresLinearPlayback = false

        pipAvailableObserver = controller?.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] controller, _ in
            let available = controller.isPictureInPicturePossible

            Task { @MainActor [weak self] in
                guard let self, self.pipController === controller else { return }

                self.isPiPAvailable = available
            }
        }
    }

    func startPiP() {
        pipController?.startPictureInPicture()
    }

    func stopPiP() {
        pipController?.stopPictureInPicture()
    }

    private func teardownPiP() {
        pipAvailableObserver = nil
        pipController?.delegate = nil
        pipController?.stopPictureInPicture()
        pipController = nil
        isPiPActive = false
        isPiPAvailable = false
        isPiPTransitioning = false
    }
}

extension AVMediaPlayer: AVPictureInPictureControllerDelegate {

    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor [weak self] in
            guard let self, self.pipController === controller else { return }

            self.isPiPTransitioning = true
        }
    }

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor [weak self] in
            guard let self, self.pipController === controller else { return }

            self.isPiPActive = true
            self.isPiPTransitioning = false
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor [weak self] in
            guard let self, self.pipController === controller else { return }

            self.isPiPActive = false
            self.isPiPTransitioning = false
        }
    }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        Task { @MainActor [weak self] in
            guard let self, self.pipController === controller else { return }

            self.isPiPActive = false
            self.isPiPTransitioning = false
            self.mediaSession?.logger.error("Unable to start Picture in Picture (\((error as NSError).code))")
        }
    }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(true)
    }
}

// MARK: - Video surface

extension AVMediaPlayer: VideoMediaPlayer {

    @ContentBuilder
    func videoPlayerBody(layout: VideoPlayer.VideoLayout) -> some View {
        AVVideoPlayerView(player: self, layout: layout)
    }

    func videoSurfaceDidMove(to window: UIWindow) {
        setupPiP()

        displayManager = window.avDisplayManager
    }
}

extension AVMediaPlayer {

    private func observeDisplayModeSwitch() {
        displayModeSwitchObserver = displayManager?.observe(\.isDisplayModeSwitchInProgress, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.player.currentItem != nil else { return }

                self.updatePlaybackState()
            }
        }
    }

    private func updatePreferredDisplayCriteria() async {
        guard let displayManager,
              let playerItem = player.currentItem,
              playerItem.status == .readyToPlay,
              let track = try? await playerItem.asset.loadTracks(withMediaType: .video).first,
              let formatDescription = try? await track.load(.formatDescriptions).first
        else { return }

        let nominalFrameRate = await (try? track.load(.nominalFrameRate)) ?? 0
        guard !Task.isCancelled, player.currentItem === playerItem, self.displayManager === displayManager else { return }

        displayManager.preferredDisplayCriteria = AVDisplayCriteria(refreshRate: nominalFrameRate, formatDescription: formatDescription)
    }
}

// MARK: - External subtitles

extension AVMediaPlayer: MediaPlayerExternalSubtitleProviding {

    func clearExternalSubtitleSelection(for item: MediaPlayerItem) {
        guard loadedItem === item else { return }

        selectExternalSubtitle(nil)
    }

    private func selectExternalSubtitle(_ stream: MediaStream?) {
        let index = stream?.index
        if let index,
           selectedExternalSubtitle == index,
           // Applying the same selection during preparation must not restart extraction.
           sidecarLoad?.index == index || sidecarTracks[index] != nil {
            return
        }

        if sidecarLoad?.index != index {
            cancelSidecarLoad()
        }
        selectedExternalSubtitle = index
        visibleCues = []
        subtitleCues = []

        guard let stream, let index else {
            externalSubtitles.setState(.idle)
            return
        }

        if sidecarTracks[index] != nil {
            externalSubtitles.setState(.ready(index))
            updateExternalSubtitleCues()
        } else {
            externalSubtitles.setState(.loading(index))
            if startSidecarLoad(stream, index: index) == nil {
                externalSubtitles.setState(.failed(index))
            }
        }
    }

    /// Preload an unselected track for skip-back replay without making it visible.
    func prepareSubtitle(_ stream: MediaStream) async -> Bool {
        guard !Task.isCancelled, stream.isSidecarSubtitle, let index = stream.index else { return false }

        if sidecarTracks[index] != nil {
            return true
        }
        if let selectedExternalSubtitle, selectedExternalSubtitle != index {
            return false
        }
        guard let load = startSidecarLoad(stream, index: index) else { return false }

        return await withTaskCancellationHandler {
            await load.task.value
        } onCancel: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, sidecarLoad?.id == load.id, selectedExternalSubtitle != index else { return }

                cancelSidecarLoad()
            }
        }
    }

    func canObserveExternalSubtitle(at index: Int) -> Bool {
        sidecarTracks[index] != nil
    }

    private func startSidecarLoad(_ stream: MediaStream, index: Int) -> (index: Int, id: UUID, task: Task<Bool, Never>)? {
        if let sidecarLoad, sidecarLoad.index == index {
            return sidecarLoad
        }
        guard let item = loadedItem,
              let client = item.mediaSession?.userSession.client,
              let url = stream.url(with: client) else { return nil }

        cancelSidecarLoad()
        var request = URLRequest(url: url)
        // Same Authorization scheme as the client's other dedicated playback downloads.
        if let token = client.accessToken {
            request.setValue("MediaBrowser Token=\"\(token)\"", forHTTPHeaderField: "Authorization")
        }
        let id = UUID()
        let subtitleSession = self.subtitleSession ?? makeSubtitleSession()
        self.subtitleSession = subtitleSession
        let task = Task { [weak self, weak item, request] in
            let track = await Self.downloadSidecar(request, session: subtitleSession)
            guard let self, sidecarLoad?.id == id else { return false }

            sidecarLoad = nil
            guard !Task.isCancelled, let item, loadedItem === item, item.mediaSession != nil else { return false }

            if let track {
                sidecarTracks[index] = track
            }

            if selectedExternalSubtitle == index {
                externalSubtitles.setState(track == nil ? .failed(index) : .ready(index))
                updateExternalSubtitleCues()
            }

            return track != nil
        }

        sidecarLoad = (index, id, task)
        return sidecarLoad
    }

    private func makeSubtitleSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20 * 60
        configuration.timeoutIntervalForResource = 20 * 60
        return URLSession(configuration: configuration)
    }

    @concurrent
    private static func downloadSidecar(_ request: URLRequest, session: URLSession) async -> WebVTT? {
        // Do not surface URLSession errors: they may include the authenticated URL.
        guard let (data, response) = try? await session.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode,
              (200 ..< 300).contains(status),
              !Task.isCancelled else { return nil }

        return try? WebVTT(data: data)
    }

    private func cancelSidecarLoad() {
        sidecarLoad?.task.cancel()
        sidecarLoad = nil
    }

    func updateExternalSubtitleCues() {
        guard let index = selectedExternalSubtitle, let track = sidecarTracks[index] else { return }

        let active: [Int] = if let item = loadedItem, item.mediaSession != nil, isReady {
            track.activeCueIndices(at: player.currentTime().seconds - item.subtitleOffset.seconds)
        } else {
            []
        }
        guard visibleCues != active else { return }

        visibleCues = active
        var text = AttributedString()
        var cues: Set<SubtitleCue> = []
        for cueIndex in active {
            let cue = track.cues[cueIndex]
            cues.insert(SubtitleCue(text: cue.text, track: index))
            if !text.characters.isEmpty {
                text.append(AttributedString("\n"))
            }
            for run in cue.runs {
                var piece = AttributedString(run.text)
                var intent: InlinePresentationIntent = []
                if run.styles.contains(.italic) {
                    intent.insert(.emphasized)
                }
                if run.styles.contains(.bold) {
                    intent.insert(.stronglyEmphasized)
                }
                if !intent.isEmpty {
                    piece.inlinePresentationIntent = intent
                }
                if run.styles.contains(.underline) {
                    piece.underlineStyle = .single
                }
                text.append(piece)
            }
        }

        externalSubtitles.show(text.characters.isEmpty ? nil : text)
        subtitleCues = cues
        loadedItem?.replaySubtitles?.refresh()
    }
}

extension AVMediaPlayer: MediaPlayerSubtitleCueProviding, @preconcurrency AVPlayerItemLegibleOutputPushDelegate {

    func canObserveSubtitleCues(at playerIndex: Int) -> Bool {
        cachedSubtitleGroup?.options.indices.contains(playerIndex) == true
    }

    func legibleOutput(
        _ output: AVPlayerItemLegibleOutput,
        didOutputAttributedStrings strings: [NSAttributedString],
        nativeSampleBuffers _: [Any],
        forItemTime _: CMTime
    ) {
        guard output === subtitleOutput, selectedExternalSubtitle == nil else { return }

        subtitleCues = Set(strings.map(\.string).filter(\.isNotEmpty).map { SubtitleCue(text: $0) })
        loadedItem?.replaySubtitles?.refresh()
    }

    func outputSequenceWasFlushed(_ output: AVPlayerItemOutput) {
        guard output === subtitleOutput, selectedExternalSubtitle == nil else { return }

        subtitleCues = []
        loadedItem?.replaySubtitles?.refresh()
    }
}
