//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

#if DEBUG
import SwiftUI

/// Opt-in simulator diagnostics for integration tests; excluded from Release.
struct AccessibilityDiagnosticView: UIViewRepresentable {

    let identifier: String
    let value: String

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isAccessibilityElement = true
        view.accessibilityIdentifier = identifier
        view.accessibilityLabel = identifier
        view.accessibilityValue = value
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        view.accessibilityValue = value
    }
}
#endif
