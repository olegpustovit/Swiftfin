//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import MediaAccessibilityKit
import SwiftUI

@MainActor
@Observable
final class ExternalSubtitlePresentation {

    enum State: Equatable {

        case idle
        case loading(Int)
        case ready(Int)
        case failed(Int)
    }

    private(set) var state: State = .idle
    private(set) var text: AttributedString?

    func setState(_ state: State) {
        if self.state != state {
            self.state = state
            text = nil
        }
    }

    func show(_ text: AttributedString?) {
        if self.text != text {
            self.text = text
        }
    }
}

@MainActor
struct ExternalSubtitleOverlay: View {

    let presentation: ExternalSubtitlePresentation

    @ContentBuilder
    var body: some View {
        GeometryReader { geometry in
            if let text = presentation.text {
                CaptionText(Text(text), baseSize: max(16, geometry.size.height * 0.045))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("externalSubtitleText")
                    .padding(.horizontal, geometry.size.width * 0.075)
                    .padding(.bottom, geometry.size.height * 0.05)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        }
        .allowsHitTesting(false)
        .focusable(false)
    }
}
