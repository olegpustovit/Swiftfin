//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import FactoryKit
import JellyfinAPI
import SwiftUI

struct CinematicHero: View {

    private enum Action: Hashable {

        case play
        case information
        case favorite
        case next
    }

    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion
    @Injected(\.currentUserSession)
    private var userSession
    @Router
    private var router
    @PlayMedia
    private var playMedia
    @FocusState
    private var focusedAction: Action?
    @State
    private var selectedID: String?
    @State
    private var isResolvingPlayback = false
    @State
    private var playbackTask: Task<Void, Never>?

    let items: [ItemEntry]

    private var selection: ItemEntry? {
        items.first { $0.itemID == selectedID } ?? items.first
    }

    private var selectedIndex: Int {
        items.firstIndex { $0.itemID == selection?.itemID } ?? 0
    }

    private func advance(by offset: Int = 1) {
        guard items.count > 1 else { return }

        selectedID = items[(selectedIndex + offset + items.count) % items.count].itemID
    }

    private func logo(for item: BaseItemDto) -> ImageSource? {
        item.imageSource(
            .logo,
            itemID: item.type == .episode ? item.parentLogoItemID : item.id,
            tag: item.type == .episode ? item.parentLogoImageTag : nil,
            environment: ImageSourceOptions(maxHeight: 120)
        )
    }

    private func toggleFavorite(_ entry: ItemEntry) {
        guard let userSession else { return }

        Task {
            do {
                try await userSession.setFavorite(entry, to: entry.snapshot.userData?.isFavorite != true)
            } catch {
                userSession.itemActionErrors.send(error)
            }
        }
    }

    @ContentBuilder
    var body: some View {
        if let entry = selection {
            let item = entry.snapshot
            VStack(alignment: .leading, spacing: 24) {
                Spacer(minLength: 160)
                ImageView(logo(for: item))
                    .image { image in
                        image.resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: 760, maxHeight: 200, alignment: .bottomLeading)
                    }
                    .failure {
                        Text(item.type == .episode ? (item.seriesName ?? item.displayTitle) : item.displayTitle)
                            .font(.system(size: 84, weight: .heavy))
                            .lineLimit(2)
                            .minimumScaleFactor(0.6)
                            .frame(maxWidth: 1100, alignment: .leading)
                            .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
                    }
                    .frame(maxWidth: 1100, maxHeight: 200, alignment: .bottomLeading)

                HStack(spacing: 18) {
                    if let episode = item.seasonEpisodeLabel {
                        Text(episode)
                    }
                    if let year = item.productionYear {
                        Text(String(year))
                    }
                    if let rating = item.officialRating {
                        Text(rating)
                            .font(.caption.bold())
                            .padding(.horizontal, 8)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(.secondary))
                    }
                    if let remaining = item.progressLabel {
                        Text(L10n.posterAccessibilityRemaining(remaining))
                    } else if let duration = item.runTimeLabel {
                        Text(duration)
                    }
                }
                .font(.callout.weight(.semibold))
                .foregroundStyle(.white.opacity(0.75))

                if let overview = item.attributedOverview {
                    Text(overview)
                        .lineLimit(2)
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(maxWidth: 900, alignment: .leading)
                }

                HStack(spacing: 28) {
                    Button {
                        guard let userSession, !isResolvingPlayback else { return }

                        isResolvingPlayback = true
                        playbackTask = Task { @MainActor in
                            defer { isResolvingPlayback = false }
                            do {
                                let provider = ItemContentGroupProvider(item: item)
                                let intent = try await provider.resolvePlaybackIntent(for: item, userSession: userSession)
                                try Task.checkCancellation()
                                guard Container.shared.currentUserSession() === userSession else { return }

                                if let intent {
                                    playMedia(intent: intent)
                                } else {
                                    router.route(to: .item(item: item))
                                }
                            } catch is CancellationError {
                            } catch {
                                userSession.itemActionErrors.send(error)
                            }
                        }
                    } label: {
                        VStack(spacing: 6) {
                            Label((item.userData?.playbackPositionTicks ?? 0) > 0 ? L10n.resume : L10n.play, systemImage: "play.fill")
                            if (item.userData?.playbackPositionTicks ?? 0) > 0 {
                                ProgressView(value: item.progressPercentage ?? 0)
                                    .tint(.primary)
                                    .frame(width: 180)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    .disabled(isResolvingPlayback)
                    .focused($focusedAction, equals: .play)
                    .accessibilityIdentifier("heroPlay")
                    .onMoveCommand { direction in
                        if direction == .left {
                            advance(by: -1)
                        }
                    }

                    Button(L10n.moreInfo, systemImage: "info.circle") {
                        router.route(to: .item(item: item))
                    }
                    .focused($focusedAction, equals: .information)
                    .accessibilityIdentifier("heroMoreInfo")

                    Button(
                        item.userData?.isFavorite == true ? L10n.removeFromFavorites : L10n.addToFavorites,
                        systemImage: item.userData?.isFavorite == true ? "checkmark" : "plus"
                    ) {
                        toggleFavorite(entry)
                    }
                    .labelStyle(.iconOnly)
                    .focused($focusedAction, equals: .favorite)

                    if items.count > 1 {
                        Button(L10n.nextFeaturedTitle, systemImage: "chevron.right") { advance() }
                            .labelStyle(.iconOnly)
                            .focused($focusedAction, equals: .next)
                            .onMoveCommand { direction in
                                if direction == .right {
                                    advance()
                                }
                            }
                    }
                }
                .buttonBorderShape(.capsule)

                HStack(spacing: 10) {
                    ForEach(Array(items.prefix(8).enumerated()), id: \.element.itemID) { index, entry in
                        Capsule()
                            .fill(entry.itemID == selection?.itemID ? Color.white : Color.white.opacity(0.3))
                            .frame(width: index == selectedIndex ? 30 : 10, height: 10)
                    }
                }
                .padding(.top, 8)
                .accessibilityHidden(true)
            }
            .padding(.horizontal, 96)
            .padding(.bottom, 56)
            // Fill the screen down to a peek of the first row, like the Apple TV app.
            .containerRelativeFrame(.vertical, alignment: .bottomLeading) { height, _ in height - 200 }
            .frame(maxWidth: .infinity, alignment: .bottomLeading)
            .background(alignment: .top) {
                // The artwork bleeds behind the first row and fades out, like the Apple TV app.
                GeometryReader { proxy in
                    ImageView(item.imageSources(for: .landscape, environment: .init(viewContext: .isBackdrop)))
                        .failure { Color.clear }
                        .aspectRatio(contentMode: .fill)
                        .frame(width: proxy.size.width, height: proxy.size.height + 260, alignment: .top)
                        .clipped()
                        .id(item.id)
                        .transition(.opacity)
                        .overlay {
                            LinearGradient(
                                stops: [
                                    .init(color: .black.opacity(0.85), location: 0),
                                    .init(color: .black.opacity(0.45), location: 0.35),
                                    .init(color: .clear, location: 0.7),
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        }
                        .overlay {
                            // Top scrim keeps the tab bar legible.
                            LinearGradient(
                                stops: [.init(color: .black.opacity(0.5), location: 0), .init(color: .clear, location: 0.2)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        }
                        .mask {
                            LinearGradient(
                                stops: [.init(color: .black, location: 0.55), .init(color: .clear, location: 1)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .focusSection()
            .animation(reduceMotion ? nil : .smooth(duration: 0.4), value: selection?.itemID)
            .task(id: items.map(\.itemID)) {
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(8)) } catch { return }
                    if focusedAction == nil, !reduceMotion, !isResolvingPlayback {
                        advance()
                    }
                }
            }
            .onChange(of: selectedID) { playbackTask?.cancel() }
            .onDisappear {
                playbackTask?.cancel()
                playbackTask = nil
            }
        }
    }
}
