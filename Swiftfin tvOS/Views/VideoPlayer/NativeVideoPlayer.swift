//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import AsyncAlgorithms
import AVKit
import Combine
import Defaults
import JellyfinAPI
import SwiftUI

/// Chooses between the native system player and Swiftfin's custom player once per presentation.
struct TVVideoPlayerRoute: View {

    let mediaSession: MediaSession

    @State
    private var usesNativeInterface: Bool

    init(mediaSession: MediaSession) {
        self.mediaSession = mediaSession
        self._usesNativeInterface = State(initialValue: NativeVideoPlayer.canPresent(mediaSession))
    }

    @ContentBuilder
    var body: some View {
        if usesNativeInterface {
            NativeVideoPlayer(mediaSession: mediaSession)
        } else {
            VideoPlayer(mediaSession: mediaSession)
        }
    }
}

/// Plays a `MediaSession` with the system `AVPlayerViewController`, so playback looks and behaves
/// like the built-in Apple TV apps: system transport bar, info panel, scrubbing, chapters,
/// contextual "Skip" buttons, and Audio/Subtitle menus backed by Jellyfin's tracks.
struct NativeVideoPlayer: View {

    @State
    private var isPresentingError = false
    @State
    private var isRetryingError = false

    @Router
    private var router

    let mediaSession: MediaSession

    /// The native interface needs the AVPlayer engine. Sessions already bound to another engine use `VideoPlayer`.
    @MainActor
    static func canPresent(_ mediaSession: MediaSession) -> Bool {
        guard Defaults[.VideoPlayer.nativeInterface] else { return false }

        if let player = mediaSession.player {
            return player is AVMediaPlayer
        }

        return Defaults[.VideoPlayer.mediaPlayerType] == .avPlayer
    }

    @ContentBuilder
    var body: some View {
        Representable(mediaSession: mediaSession)
            .ignoresSafeArea()
            .onChange(of: mediaSession.state, initial: true) { _, newState in
                if newState == .error {
                    isRetryingError = false
                }
                isPresentingError = newState == .error

                if newState == .stopped {
                    router.dismiss()
                }
            }
            .alert(
                L10n.error,
                isPresented: $isPresentingError
            ) {
                Button(L10n.retry) {
                    isRetryingError = true
                    mediaSession.retry()
                }

                Button(L10n.close, role: .cancel) {
                    mediaSession.stop()
                    router.dismiss()
                }
            } message: {
                Text(mediaSession.failureMessage ?? L10n.unableToLoadThisItem)
            }
            .onChange(of: isPresentingError) { _, presented in
                if !presented, !isRetryingError, mediaSession.state == .error {
                    mediaSession.stop()
                    router.dismiss()
                }
            }
            .colorScheme(.dark)
            .persistentSystemOverlays(.hidden)
            .toolbar(.hidden, for: .navigationBar)
    }

    private struct Representable: UIViewControllerRepresentable {

        let mediaSession: MediaSession

        func makeUIViewController(context: Context) -> NativePlayerContainerController {
            NativePlayerContainerController(mediaSession: mediaSession)
        }

        func updateUIViewController(_ uiViewController: NativePlayerContainerController, context: Context) {}

        static func dismantleUIViewController(_ uiViewController: NativePlayerContainerController, coordinator: ()) {
            uiViewController.invalidate()
        }
    }
}

// MARK: - NativePlayerContainerController

/// Hosts an unmodified `AVPlayerViewController` (Apple does not support subclassing it)
/// and bridges it to the `MediaSession`.
@MainActor
final class NativePlayerContainerController: UIViewController, AVPlayerViewControllerDelegate {

    private let mediaSession: MediaSession
    private var engine: AVMediaPlayer?
    private let playerViewController = AVPlayerViewController()

    private let activityIndicator = UIActivityIndicatorView(style: .large)
    private var observations: Set<AnyCancellable> = []
    private var speedObservation: NSKeyValueObservation?
    private var tickTimer: Timer?
    private var isDismissing = false
    private var isPictureInPictureActive = false
    private var upNextCountdown = UpNextCountdown()
    private var upNextOverlay: UIHostingController<NativeUpNextCard>?
    private var upNextSignature: String?

    private var contextualActionIDs: [String] = []
    private weak var markedPlayerItem: AVPlayerItem?
    private var markerTask: Task<Void, Never>?
    /// Outlives the stream, so that changing tracks or quality doesn't download the images again.
    private var chapterArtwork: (itemID: String?, images: [URL: Data]) = (nil, [:])

    #if DEBUG
    private var diagnosticsView: UIView?
    #endif

    init(mediaSession: MediaSession) {
        self.mediaSession = mediaSession
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = .black

        let engine: AVMediaPlayer = if let attached = mediaSession.player as? AVMediaPlayer {
            attached
        } else {
            AVMediaPlayer()
        }

        // Read while attaching, so it has to be set first.
        engine.usesSystemInterface = true

        if mediaSession.player == nil, mediaSession.state != .stopped {
            mediaSession.attach(player: engine)
        }

        self.engine = engine
        engine.forwardsPlaybackRequests = true

        let controller = playerViewController
        controller.delegate = self
        controller.player = engine.player

        // The engine applies the display criteria itself so that it can track mode switches.
        controller.appliesPreferredDisplayCriteriaAutomatically = false
        controller.allowsPictureInPicturePlayback = true
        controller.transportBarIncludesTitleView = true
        controller.playbackControlsIncludeInfoViews = true
        controller.playbackControlsIncludeTransportBar = true
        // Jellyfin's subtitle menu replaces the system one so that every server track can be chosen,
        // including tracks that require the server to produce a new stream.
        controller.allowedSubtitleOptionLanguages = []

        configureSpeeds()

        addChild(controller)
        controller.view.frame = view.bounds
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(controller.view)
        controller.didMove(toParent: self)

        addOverlay(to: controller, subtitles: engine.externalSubtitles)

        if mediaSession.queue != nil, mediaSession.item.type == .episode {
            let episodes = UIHostingController(rootView: NativeEpisodesInfoView(mediaSession: mediaSession))
            episodes.title = L10n.episodes
            episodes.preferredContentSize = CGSize(width: 1920, height: 420)
            episodes.view.backgroundColor = .clear
            controller.customInfoViewControllers = [episodes]
        }

        activityIndicator.color = .white
        activityIndicator.hidesWhenStopped = true
        activityIndicator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(activityIndicator)

        NSLayoutConstraint.activate([
            activityIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            activityIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])

        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-playbackDiagnostics") {
            let diagnostics = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
            diagnostics.isAccessibilityElement = true
            diagnostics.accessibilityIdentifier = "nativePlaybackDiagnostics"
            diagnostics.accessibilityLabel = "Playback diagnostics"
            view.addSubview(diagnostics)
            diagnosticsView = diagnostics
        }
        #endif

        startObserving(engine)
    }

    private func addOverlay(to controller: AVPlayerViewController, subtitles: ExternalSubtitlePresentation) {
        guard let contentOverlayView = controller.contentOverlayView else { return }

        let overlay = UIHostingController(rootView: NativePlayerOverlay(mediaSession: mediaSession, subtitles: subtitles))
        overlay.view.backgroundColor = .clear
        overlay.view.isUserInteractionEnabled = false
        overlay.view.translatesAutoresizingMaskIntoConstraints = false

        controller.addChild(overlay)
        contentOverlayView.addSubview(overlay.view)
        overlay.didMove(toParent: controller)

        NSLayoutConstraint.activate([
            overlay.view.topAnchor.constraint(equalTo: contentOverlayView.topAnchor),
            overlay.view.bottomAnchor.constraint(equalTo: contentOverlayView.bottomAnchor),
            overlay.view.leadingAnchor.constraint(equalTo: contentOverlayView.leadingAnchor),
            overlay.view.trailingAnchor.constraint(equalTo: contentOverlayView.trailingAnchor),
        ])
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        [playerViewController]
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        isDismissing = false

        if let window = view.window {
            engine?.videoSurfaceDidMove(to: window)
        }

        startTicking()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)

        // Only a real dismissal ends playback; being covered by another presentation does not.
        isDismissing = false
        var ancestor: UIViewController? = self

        while let controller = ancestor {
            if controller.isBeingDismissed || controller.isMovingFromParent {
                isDismissing = true
                break
            }

            ancestor = controller.parent
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)

        if !isPictureInPictureActive {
            tickTimer?.invalidate()
            tickTimer = nil
        }

        if isDismissing, !isPictureInPictureActive {
            markerTask?.cancel()
            mediaSession.stop()
        }
    }

    func invalidate() {
        tickTimer?.invalidate()
        tickTimer = nil
        observations.removeAll()
        markerTask?.cancel()
        markerTask = nil
        speedObservation = nil
        removeUpNextOverlay()

        // Another native controller may already be driving this engine.
        if mediaSession.state == .stopped || mediaSession.player !== engine {
            engine?.forwardsPlaybackRequests = false
            engine?.usesSystemInterface = false
        }

        playerViewController.player = nil
    }

    // MARK: - Speed

    private func configureSpeeds() {
        var speeds = AVPlaybackSpeed.systemDefaultSpeeds
        let rate = Float(mediaSession.effectiveRate)

        if !speeds.contains(where: { abs($0.rate - rate) < 0.01 }) {
            speeds.append(AVPlaybackSpeed(rate: rate, localizedName: "\(rate.formatted())×"))
            speeds.sort { $0.rate < $1.rate }
        }

        playerViewController.speeds = speeds

        if let speed = speeds.first(where: { abs($0.rate - rate) < 0.01 }) {
            playerViewController.selectSpeed(speed)
        }

        let session = mediaSession

        speedObservation = playerViewController.observe(\.selectedSpeed, options: [.new]) { [weak session] controller, _ in
            MainActor.assumeIsolated {
                guard let session,
                      let rate = controller.selectedSpeed?.rate,
                      abs(Double(rate) - session.rate) > 0.001 else { return }

                session.rate = Double(rate)
            }
        }
    }

    private func syncSelectedSpeed() {
        let rate = Float(mediaSession.effectiveRate)

        guard let selected = playerViewController.selectedSpeed, abs(selected.rate - rate) > 0.01 else { return }

        let speed: AVPlaybackSpeed
        if let existing = playerViewController.speeds.first(where: { abs($0.rate - rate) < 0.01 }) {
            speed = existing
        } else {
            speed = AVPlaybackSpeed(rate: rate, localizedName: "\(rate.formatted())×")
            playerViewController.speeds = (playerViewController.speeds + [speed]).sorted { $0.rate < $1.rate }
        }
        playerViewController.selectSpeed(speed)
    }

    // MARK: - State

    private func startTicking() {
        guard tickTimer == nil else { return }

        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tick()
            }
        }

        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    /// Skip buttons and the next episode countdown depend on the position. Everything else is observed.
    private func tick() {
        updateUpNextOverlay()
        updateContextualActions()

        #if DEBUG
        if let diagnosticsView, let engine {
            let time = engine.player.currentTime()
            let value: [String: Any] = [
                "position": time.isNumeric ? time.seconds : -1,
                "captions": engine.subtitleCues.map(\.text).sorted(),
                "paused": engine.player.rate == 0,
                "requestedPaused": mediaSession.playbackRequestStatus == .paused,
                "subtitleSelection": engine.subtitleDiagnostics,
                "contextualActions": contextualActionIDs,
                "nextItem": mediaSession.queue?.nextItem?.item.name ?? "none",
                "sessionPosition": mediaSession.seconds.seconds,
            ]
            if let data = try? JSONSerialization.data(withJSONObject: value),
               let text = String(data: data, encoding: .utf8) {
                diagnosticsView.accessibilityValue = text
            }
        }
        #endif
    }

    private struct LoadingState: Equatable {

        let state: MediaSession._State
        let activity: MediaSession.Activity?
    }

    private func startObserving(_ engine: AVMediaPlayer) {
        observe { controller in
            LoadingState(state: controller.mediaSession.state, activity: controller.mediaSession.activity)
        } onChange: { controller, _ in
            controller.updateActivityIndicator()
        }

        observe { $0.currentMenuModel() } onChange: { $0.updateMenus($1) }

        observe { $0.mediaSession.effectiveRate } onChange: { controller, _ in
            controller.syncSelectedSpeed()
        }

        engine.player
            .publisher(for: \.currentItem, options: [.initial, .new])
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.updateActivityIndicator()
                    self?.updateNavigationMarkers()
                }
            }
            .store(in: &observations)
    }

    /// Calls \`onChange\` with the current value and again whenever it differs.
    private func observe<Value: Equatable & Sendable>(
        _ value: @escaping @MainActor @Sendable (NativePlayerContainerController) -> Value,
        onChange: @escaping @MainActor (NativePlayerContainerController, Value) -> Void
    ) {
        let values = ObservableValues<Value?> { [weak self] in
            guard let self else { return nil }

            return value(self)
        }

        Task { [weak self] in
            for await newValue in values.removeDuplicates() {
                guard !Task.isCancelled, let self else { return }

                if let newValue {
                    onChange(self, newValue)
                }
            }
        }
        .asAnyCancellable()
        .store(in: &observations)
    }

    private func updateActivityIndicator() {
        let isLoading: Bool = switch mediaSession.activity {
        case .loading, .switchingDisplay:
            true
        default:
            mediaSession.state != .error && mediaSession.state != .stopped && engine?.player.currentItem == nil
        }

        if isLoading {
            activityIndicator.startAnimating()
        } else {
            activityIndicator.stopAnimating()
        }
    }

    // MARK: - Transport bar menus

    /// Everything the menus show, so that they are only rebuilt, which closes an open menu, when it changes.
    private struct MenuModel: Equatable {

        struct Track: Equatable {

            let index: Int
            let title: String
            let detail: String?
        }

        struct Version: Equatable {

            let id: String?
            let title: String
        }

        let subtitles: [Track]
        let selectedSubtitle: Int
        let audio: [Track]
        let selectedAudio: Int?
        let versions: [Version]
        let selectedVersion: String?
        let bitrates: [PlaybackBitrate]
        let selectedBitrate: PlaybackBitrate
        let resolutions: [PlaybackResolution]
        let selectedResolution: PlaybackResolution
    }

    private func currentMenuModel() -> MenuModel? {
        guard mediaSession.state != .error,
              mediaSession.state != .stopped,
              let item = mediaSession.menuItem else { return nil }

        // While a replacement stream loads, show what was asked for rather than the outgoing stream.
        let isChanging = mediaSession.isChangingStream
        let configuration = isChanging ? mediaSession.intent.configuration : item.configuration
        let subtitleState = engine?.externalSubtitles.state

        let subtitles = item.subtitleStreams.compactMap { stream -> MenuModel.Track? in
            guard let index = stream.index, index >= 0 else { return nil }

            let detail: String? = switch subtitleState {
            case .loading(index):
                L10n.preparingSubtitles
            case .failed(index):
                L10n.unableToLoadSubtitles
            default:
                Self.subtitleDetail(for: stream)
            }

            return .init(index: index, title: stream.displayTitle ?? L10n.unknown, detail: detail)
        }

        let audio = item.audioStreams.compactMap { stream -> MenuModel.Track? in
            guard let index = stream.index, index >= 0 else { return nil }

            return .init(index: index, title: stream.displayTitle ?? L10n.unknown, detail: nil)
        }

        return MenuModel(
            subtitles: subtitles,
            selectedSubtitle: isChanging ? configuration.subtitleStreamIndex ?? -1 : item.effectiveSubtitleStreamIndex,
            audio: audio,
            selectedAudio: configuration.audioStreamIndex,
            versions: (item.baseItem.mediaSources ?? []).map { .init(id: $0.id, title: $0.displayTitle) },
            selectedVersion: isChanging ? configuration.mediaSourceID : item.mediaSource.id,
            bitrates: item.mediaSource.supportedBitrates,
            selectedBitrate: configuration.requestedBitrate,
            resolutions: item.baseItem.mediaType == .video ? PlaybackResolution.allCases : [],
            selectedResolution: configuration.maxResolution
        )
    }

    private static func subtitleDetail(for stream: MediaStream) -> String? {
        var details: [String] = []

        if stream.isForcedSubtitle {
            details.append(L10n.forced)
        }

        if stream.isExternal == true {
            details.append(L10n.external)
        }

        if let codec = stream.codec?.uppercased(),
           codec.isNotEmpty,
           stream.displayTitle?.localizedCaseInsensitiveContains(codec) != true {
            details.append(codec)
        }

        return details.isEmpty ? nil : details.joined(separator: " · ")
    }

    private func updateMenus(_ model: MenuModel?) {
        guard let model else {
            playerViewController.transportBarCustomMenuItems = []
            return
        }

        playerViewController.transportBarCustomMenuItems = [
            subtitleMenu(model),
            audioMenu(model),
            qualityMenu(model),
        ]
            .compactMap(\.self)
    }

    // Actions look up the session's current item when chosen, as the stream may be replaced while a menu is open.

    private func subtitleMenu(_ model: MenuModel) -> UIMenu? {
        guard model.subtitles.isNotEmpty else { return nil }

        let selected = model.selectedSubtitle

        let off = UIAction(title: L10n.off, state: selected < 0 ? .on : .off) { [weak mediaSession] _ in
            mediaSession?.selectTracks(audio: nil, subtitle: -1)
        }

        let tracks = model.subtitles.map { track in
            UIAction(
                title: track.title,
                subtitle: track.detail,
                state: track.index == selected ? .on : .off
            ) { [weak mediaSession] _ in
                // Choosing the selected track again retries a failed one.
                mediaSession?.selectTracks(audio: nil, subtitle: track.index)
            }
        }

        return UIMenu(
            title: L10n.subtitles,
            image: UIImage(systemName: selected >= 0 ? "captions.bubble.fill" : "captions.bubble"),
            options: [.singleSelection],
            children: [off] + tracks
        )
    }

    private func audioMenu(_ model: MenuModel) -> UIMenu? {
        guard model.audio.count > 1 else { return nil }

        let tracks = model.audio.map { track in
            UIAction(
                title: track.title,
                state: track.index == model.selectedAudio ? .on : .off
            ) { [weak mediaSession] _ in
                guard track.index != model.selectedAudio else { return }

                mediaSession?.selectTracks(audio: track.index, subtitle: nil)
            }
        }

        return UIMenu(
            title: L10n.audio,
            image: UIImage(systemName: "waveform"),
            options: [.singleSelection],
            children: tracks
        )
    }

    private func qualityMenu(_ model: MenuModel) -> UIMenu? {
        var sections: [UIMenuElement] = []

        if model.versions.count > 1 {
            let actions = model.versions.map { version in
                UIAction(
                    title: version.title,
                    state: version.id == model.selectedVersion ? .on : .off
                ) { [weak mediaSession] _ in
                    guard version.id != model.selectedVersion, let mediaSession, let item = mediaSession.menuItem else { return }

                    var intent = mediaSession.isChangingStream ? mediaSession.intent : item.resumingIntent(at: mediaSession.seconds)
                    intent.configuration.selectMediaSource(id: version.id)
                    mediaSession.playNewItem(intent: intent)
                }
            }

            sections.append(UIMenu(title: L10n.version, options: [.singleSelection], children: actions))
        }

        if model.bitrates.isNotEmpty {
            let actions = model.bitrates.map { bitrate in
                UIAction(
                    title: Self.title(for: bitrate),
                    state: bitrate == model.selectedBitrate ? .on : .off
                ) { [weak mediaSession] _ in
                    guard bitrate != model.selectedBitrate else { return }

                    mediaSession?.setBitrate(bitrate: bitrate)
                }
            }

            sections.append(UIMenu(title: L10n.playbackQuality, options: [.singleSelection], children: actions))
        }

        if model.resolutions.isNotEmpty {
            let actions = model.resolutions.map { resolution in
                UIAction(
                    title: resolution == .max ? L10n.maximum : "\(resolution.rawValue)p",
                    state: resolution == model.selectedResolution ? .on : .off
                ) { [weak mediaSession] _ in
                    guard resolution != model.selectedResolution else { return }

                    mediaSession?.setResolution(resolution: resolution)
                }
            }

            sections.append(UIMenu(title: L10n.resolution, options: [.singleSelection], children: actions))
        }

        guard sections.isNotEmpty else { return nil }

        return UIMenu(
            title: L10n.playbackQuality,
            image: UIImage(systemName: "gearshape"),
            children: sections
        )
    }

    private static func title(for bitrate: PlaybackBitrate) -> String {
        switch bitrate {
        case .auto:
            L10n.auto
        case .max:
            L10n.maximum
        default:
            bitrate.rawValue.formatted(.bitRate)
        }
    }

    // MARK: - Contextual actions

    private var contextualPlaybackItemID: ObjectIdentifier?

    private func updateContextualActions() {
        let playbackItemID = mediaSession.playbackItem.map(ObjectIdentifier.init)
        var actions: [(id: String, action: UIAction)] = []

        if let skip = skipSegmentAction() {
            actions.append(skip)
        }

        if let next = nextItemAction() {
            // AVKit focuses the trailing contextual action, so Cancel goes first
            // and Next Episode stays the default for a single Select press.
            if upNextOverlay != nil, !upNextCountdown.isCancelled {
                let cancel = UIAction(title: L10n.cancel, image: UIImage(systemName: "xmark")) { [weak self] _ in
                    guard let self, mediaSession.playbackItem.map(ObjectIdentifier.init) == playbackItemID else { return }

                    upNextCountdown.cancel()
                    removeUpNextOverlay()
                    updateContextualActions()
                }
                actions.append(("next.cancel", cancel))
            }
            actions.append(next)
        }

        let ids = actions.map(\.id)
        guard ids != contextualActionIDs || playbackItemID != contextualPlaybackItemID else { return }

        contextualPlaybackItemID = playbackItemID
        contextualActionIDs = ids
        playerViewController.contextualActions = actions.map(\.action)
    }

    private func skipSegmentAction() -> (id: String, action: UIAction)? {
        guard let item = mediaSession.playbackItem,
              let observer = item.segments,
              mediaSession.state == .playback,
              mediaSession.canSeek,
              !mediaSession.isSeeking else { return nil }

        let position = mediaSession.seconds
        let duration = mediaSession.playbackState.duration ?? mediaSession.item.runtime

        guard let segment = observer.segments.first(where: { $0.skipTarget(at: position, duration: duration) != nil }) else { return nil }

        // Credits roll into the next item instead when one is queued.
        if segment.type == .outro, mediaSession.queue?.nextItem != nil {
            return nil
        }

        guard let title = segment.skipTitle else { return nil }

        let action = UIAction(title: title, image: UIImage(systemName: "forward.end.fill")) { [weak self, weak item] _ in
            guard let self,
                  let item,
                  mediaSession.playbackItem === item,
                  mediaSession.state == .playback,
                  mediaSession.canSeek,
                  !mediaSession.isSeeking,
                  let target = segment.skipTarget(
                      at: mediaSession.seconds,
                      duration: mediaSession.playbackState.duration ?? mediaSession.item.runtime
                  ) else { return }

            mediaSession.seek(to: target)
        }

        return ("segment:\(segment.id)", action)
    }

    private var activeCredits: MediaSegment? {
        guard mediaSession.state == .playback, !mediaSession.isSeeking else { return nil }

        let duration = mediaSession.playbackState.duration ?? mediaSession.item.runtime
        return mediaSession.playbackItem?.segments?.activeOutro(at: mediaSession.seconds, duration: duration)
    }

    private func nextItemAction() -> (id: String, action: UIAction)? {
        guard let item = mediaSession.playbackItem,
              let next = mediaSession.queue?.nextItem,
              let nextID = next.item.id,
              activeCredits != nil else { return nil }

        let title = next.item.type == .episode ? L10n.nextEpisode : L10n.nextItem
        let action = UIAction(title: title, image: UIImage(systemName: "forward.fill")) { [weak self, weak item] _ in
            guard let self,
                  let item,
                  mediaSession.playbackItem === item,
                  mediaSession.canControlPlayback,
                  let next = mediaSession.queue?.nextItem,
                  next.item.id == nextID,
                  activeCredits != nil else { return }

            mediaSession.playNewItem(intent: next, startPlaying: true)
        }

        return ("next:\(nextID)", action)
    }

    private func updateUpNextOverlay() {
        let next = mediaSession.queue?.nextItem
        let duration = mediaSession.playbackState.duration ?? mediaSession.item.runtime
        // A nonterminal credits segment can be followed by a post-credits scene.
        let eligible = next != nil && duration.flatMap { runtime in
            activeCredits.map { $0.end >= runtime - .seconds(1) }
        } == true &&
            !isPictureInPictureActive
        let autoplay = mediaSession.userSession.userData.configuration?.enableNextEpisodeAutoPlay != false
        let advance = upNextCountdown.update(
            itemID: mediaSession.item.id,
            eligible: eligible,
            playing: mediaSession.playbackState.isPlaying && !mediaSession.playbackState.isBuffering && autoplay,
            now: ProcessInfo.processInfo.systemUptime
        )
        if advance, let next {
            upNextCountdown.cancel()
            removeUpNextOverlay()
            mediaSession.playNewItem(intent: next, startPlaying: true)
            return
        }
        guard eligible,
              autoplay,
              !upNextCountdown.isCancelled,
              !isPictureInPictureActive,
              let next,
              let overlayView = playerViewController.contentOverlayView else {
            removeUpNextOverlay()
            return
        }

        let seconds = max(1, Int(ceil(upNextCountdown.remaining)))
        let signature = "\(next.item.id ?? ""):\(seconds)"
        guard signature != upNextSignature else { return }

        upNextSignature = signature
        let card = NativeUpNextCard(item: next.item, seconds: seconds)
        if let upNextOverlay {
            upNextOverlay.rootView = card
        } else {
            let host = UIHostingController(rootView: card)
            host.view.backgroundColor = .clear
            host.view.translatesAutoresizingMaskIntoConstraints = false
            host.view.isUserInteractionEnabled = false
            playerViewController.addChild(host)
            overlayView.addSubview(host.view)
            NSLayoutConstraint.activate([
                host.view.trailingAnchor.constraint(equalTo: overlayView.trailingAnchor, constant: -80),
                host.view.bottomAnchor.constraint(equalTo: overlayView.bottomAnchor, constant: -180),
                host.view.widthAnchor.constraint(equalToConstant: 540),
                host.view.heightAnchor.constraint(equalToConstant: 180),
            ])
            host.didMove(toParent: playerViewController)
            upNextOverlay = host
        }
    }

    private func removeUpNextOverlay() {
        upNextOverlay?.willMove(toParent: nil)
        upNextOverlay?.view.removeFromSuperview()
        upNextOverlay?.removeFromParent()
        upNextOverlay = nil
        upNextSignature = nil
    }

    // MARK: - Chapters

    private func updateNavigationMarkers() {
        guard let playerItem = engine?.player.currentItem,
              playerItem !== markedPlayerItem,
              let item = mediaSession.playbackItem,
              item.url == (playerItem.asset as? AVURLAsset)?.url else { return }

        markedPlayerItem = playerItem
        markerTask?.cancel()

        // Drop duplicate start times so every marker has a non-empty range.
        var seen: Set<Duration> = []
        let chapters = item.chapters
            .sorted { $0.startSeconds < $1.startSeconds }
            .filter { seen.insert($0.startSeconds).inserted }

        guard chapters.count > 1 else {
            playerItem.navigationMarkerGroups = []
            return
        }

        if chapterArtwork.itemID != item.baseItem.id {
            chapterArtwork = (item.baseItem.id, [:])
        }

        let runtime = item.baseItem.runtime

        playerItem.navigationMarkerGroups = [Self.markerGroup(for: chapters, runtime: runtime, artwork: chapterArtwork.images)]

        let missing = chapters.compactMap(\.imageSource?.url).filter { chapterArtwork.images[$0] == nil }
        guard missing.isNotEmpty else { return }

        markerTask = Task { [weak self, weak playerItem] in
            await withTaskGroup(of: (URL, Data?).self) { group in
                var remaining = missing.makeIterator()

                func addNext() {
                    guard let url = remaining.next() else { return }

                    group.addTask { await (url, Self.downloadArtwork(from: url)) }
                }

                for _ in 0 ..< Self.concurrentArtworkDownloads {
                    addNext()
                }

                for await (url, data) in group {
                    guard !Task.isCancelled else { return }

                    self?.chapterArtwork.images[url] = data
                    addNext()
                }
            }

            guard !Task.isCancelled, let self, let playerItem, playerItem === markedPlayerItem else { return }

            playerItem.navigationMarkerGroups = [Self.markerGroup(for: chapters, runtime: runtime, artwork: chapterArtwork.images)]
        }
    }

    private static let concurrentArtworkDownloads = 3

    /// Downloads a chapter image and shrinks it to the size of a marker thumbnail.
    @concurrent
    private nonisolated static func downloadArtwork(from url: URL) async -> Data? {
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }

        return ChapterArtwork.thumbnail(from: data)
    }

    private static func markerGroup(
        for chapters: [ChapterInfo.FullInfo],
        runtime: Duration?,
        artwork: [URL: Data]
    ) -> AVNavigationMarkersGroup {
        let markers = chapters.enumerated().map { offset, chapter in
            let start = chapter.startSeconds
            var end = chapters[safe: offset + 1]?.startSeconds ?? runtime ?? start + .seconds(1)

            if end <= start {
                end = start + .seconds(1)
            }

            var metadata: [AVMetadataItem] = []

            let title = AVMutableMetadataItem()
            title.identifier = .commonIdentifierTitle
            title.value = (chapter.chapterInfo.name ?? .emptyDash) as NSString
            title.extendedLanguageTag = "und"
            metadata.append(title)

            if let url = chapter.imageSource?.url, let jpeg = artwork[url] {
                let artworkItem = AVMutableMetadataItem()
                artworkItem.identifier = .commonIdentifierArtwork
                artworkItem.value = jpeg as NSData
                artworkItem.dataType = kCMMetadataBaseDataType_JPEG as String
                artworkItem.extendedLanguageTag = "und"
                metadata.append(artworkItem)
            }

            let timeRange = CMTimeRange(
                start: CMTime(seconds: start.seconds, preferredTimescale: 600),
                end: CMTime(seconds: end.seconds, preferredTimescale: 600)
            )

            return AVTimedMetadataGroup(items: metadata, timeRange: timeRange)
        }

        return AVNavigationMarkersGroup(title: nil, timedNavigationMarkers: markers)
    }

    // MARK: - AVPlayerViewControllerDelegate

    nonisolated func playerViewControllerWillStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
        MainActor.assumeIsolated {
            isPictureInPictureActive = true
            removeUpNextOverlay()
        }
    }

    nonisolated func playerViewControllerShouldAutomaticallyDismissAtPictureInPictureStart(
        _ playerViewController: AVPlayerViewController
    ) -> Bool {
        // Keep the SwiftUI route and its session alive while AVKit owns the video surface.
        false
    }

    nonisolated func playerViewControllerDidStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
        MainActor.assumeIsolated {
            isPictureInPictureActive = false
            startTicking()
        }
    }

    nonisolated func playerViewController(
        _ playerViewController: AVPlayerViewController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        MainActor.assumeIsolated { isPictureInPictureActive = false }
    }

    nonisolated func playerViewControllerShouldDismiss(_ playerViewController: AVPlayerViewController) -> Bool {
        MainActor.assumeIsolated {
            // AVKit is embedded, so the SwiftUI route owns dismissal. Stopping also
            // saves the resume point and tears down the server playback session.
            mediaSession.stop()
        }
        return false
    }

    nonisolated func playerViewController(
        _ playerViewController: AVPlayerViewController,
        didSelect mediaSelectionOption: AVMediaSelectionOption?,
        in mediaSelectionGroup: AVMediaSelectionGroup
    ) {
        MainActor.assumeIsolated {
            syncSystemSelection(mediaSelectionOption, in: mediaSelectionGroup)
        }
    }

    /// Keeps Jellyfin's track configuration in sync when a system menu changes the selection.
    private func syncSystemSelection(_ option: AVMediaSelectionOption?, in group: AVMediaSelectionGroup) {
        guard let item = mediaSession.playbackItem else { return }

        let isAudio = group.options.contains { $0.hasMediaCharacteristic(.audible) }
        let streams = isAudio ? item.audioStreams : item.subtitleStreams
        let playerIndex = option.flatMap { group.options.firstIndex(of: $0) }
        let index = playerIndex.flatMap { playerIndex in
            streams.first { item.indexMap.playerIndex(for: $0.index) == playerIndex }?.index
        }

        if isAudio {
            guard let index, index != item.selectedAudioStreamIndex else { return }

            mediaSession.selectTracks(audio: index, subtitle: nil)
        } else {
            // No option means the system turned subtitles off.
            guard let subtitle = option == nil ? -1 : index, subtitle != item.effectiveSubtitleStreamIndex else { return }

            mediaSession.selectTracks(audio: nil, subtitle: subtitle)
        }
    }

    nonisolated func playerViewController(
        _ playerViewController: AVPlayerViewController,
        willResumePlaybackAfterUserNavigatedFrom oldTime: CMTime,
        to targetTime: CMTime
    ) {
        MainActor.assumeIsolated {
            guard let engine, targetTime.isNumeric else { return }

            // Keep the session timeline current after native scrubbing instead of waiting for the next tick.
            mediaSession.playerDidUpdatePosition(.seconds(targetTime.seconds), from: engine)
        }
    }
}

// MARK: - Overlay

/// Drawn above the video and below the system controls.
private struct NativePlayerOverlay: View {

    let mediaSession: MediaSession
    let subtitles: ExternalSubtitlePresentation

    private var subtitleMessage: String? {
        switch subtitles.state {
        case .loading:
            L10n.preparingSubtitles
        case .failed:
            L10n.unableToLoadSubtitles
        case .idle, .ready:
            nil
        }
    }

    @ContentBuilder
    var body: some View {
        ExternalSubtitleOverlay(presentation: subtitles)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) {
                VStack(spacing: 16) {
                    TransientNote(trigger: subtitles.state, message: subtitleMessage)

                    TransientNote(trigger: mediaSession.commandError, message: mediaSession.commandError)
                }
                .padding(.top, 40)
            }
    }
}

/// A short message that leaves by itself. It is shown anew whenever \`trigger\` changes.
private struct TransientNote<Trigger: Equatable>: View {

    let trigger: Trigger
    let message: String?

    @State
    private var isPresented = false

    @ContentBuilder
    var body: some View {
        ZStack {
            if isPresented, let message {
                Text(message)
                    .font(.caption)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .background(.thinMaterial, in: Capsule())
            }
        }
        .task(id: trigger) {
            isPresented = message != nil

            do {
                try await Task.sleep(for: .seconds(5))
            } catch {
                return
            }

            isPresented = false
        }
    }
}
