//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import JellyfinAPI
import Logging
import SwiftUI

struct PlayButton: View {

    @AppTheme
    private var theme

    @Bindable
    var provider: ItemContentGroupProvider

    @PlayMedia
    private var playMedia

    private var mediaSource: String? {
        guard provider.playbackIntent?.item.mediaSources?.count ?? 0 > 1 else { return nil }

        return provider.playbackIntent?.mediaSource?.displayTitle
    }

    private func play(fromBeginning: Bool = false) {
        provider.logger.info("Detail play action selected")
        guard var playbackIntent = provider.playbackIntent else {
            provider.logger.error("Play selected with no playback intent")
            return
        }

        if fromBeginning {
            playbackIntent.configuration.startSeconds = .zero
        }

        playMedia(intent: playbackIntent)
    }

    @ContentBuilder
    private var resumeButton: some View {
        Button {
            play()
        } label: {
            HStack {
                Image(systemName: "play.fill")

                VStack(spacing: 2) {
                    Text(provider.playbackIntent?.item.playButtonLabel ?? L10n.play)

                    if let mediaSource {
                        Marquee(mediaSource, speed: 40, delay: 3, fade: 5)
                            .font(.caption)
                            .fontWeight(.medium)
                    }

                    if let item = provider.playbackIntent?.item,
                       (item.userData?.playbackPositionTicks ?? 0) > 0 {
                        if let remaining = item.progressLabel {
                            Text(L10n.posterAccessibilityRemaining(remaining)).font(.caption2)
                        }
                        ProgressView(value: item.progressPercentage ?? 0)
                            .frame(maxWidth: 240)
                            .tint(.primary)
                            .accessibilityHidden(true)
                    }
                }
            }
            .font(.callout)
            .fontWeight(.semibold)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .backport
            .glassEffect(
                .regular.selection(
                    tint: theme.accentColor,
                    foregroundColor: theme.accentColor.overlayColor
                ),
                in: .capsule
            )
        }
        .buttonBorderShape(.capsule)
        .buttonStyle(BasicHoverButtonStyle())
        .accessibilityIdentifier("detailPlay")
        .accessibilityLabel(L10n.play)
        .accessibilityValue(provider.playbackIntent?.item.playButtonLabel ?? L10n.play)
        .contextMenu {
            if (provider.playbackIntent?.item.userData?.playbackPositionTicks ?? 0) > 0 {
                Button(L10n.playFromBeginning, systemImage: "gobackward") {
                    play(fromBeginning: true)
                }
            }
        }
        .disabled(provider.playbackIntent == nil)
    }

    @ContentBuilder
    var body: some View {
        resumeButton
    }
}

struct StartOverButton: View {

    @Bindable
    var provider: ItemContentGroupProvider
    @PlayMedia
    private var playMedia

    @ContentBuilder
    var body: some View {
        Button(L10n.playFromBeginning, systemImage: "gobackward") {
            guard var intent = provider.playbackIntent else { return }

            intent.configuration.startSeconds = .zero
            playMedia(intent: intent)
        }
        .buttonBorderShape(.capsule)
        .accessibilityIdentifier("startOver")
    }
}
