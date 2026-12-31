//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import JellyfinAPI
import SwiftUI

/// Supplemental artwork for AVKit's focusable Next Episode and Cancel actions.
struct NativeUpNextCard: View {

    let item: BaseItemDto
    let seconds: Int

    @ContentBuilder
    var body: some View {
        HStack(spacing: 20) {
            ImageView(item.imageSources(for: .landscape, environment: .init(maxWidth: 280)))
                .failure { Image(systemName: "play.rectangle.fill").resizable().scaledToFit().padding(24) }
                .aspectRatio(contentMode: .fill)
                .frame(width: 240, height: 135)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 8) {
                Text(item.type == .episode ? L10n.nextEpisode : L10n.nextItem)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(item.displayTitle)
                    .font(.callout.bold())
                    .lineLimit(2)
                Text(seconds.formatted())
                    .font(.title2.monospacedDigit().bold())
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("nativeUpNextCountdown")
    }
}
