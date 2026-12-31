//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Defaults
import FactoryKit
import SwiftUI

struct ThemePreferencesModifier: ViewModifier {

    @Injected(\.userSessionManager)
    private var userSessionManager

    @ContentBuilder
    func body(content: Content) -> some View {
        content
            .modifier(StoredThemePreferencesModifier(userID: userSessionManager.currentSession?.user.id))
    }
}

private struct StoredThemePreferencesModifier: ViewModifier {

    @Default
    private var userAccentColor: Color

    let userID: String?

    init(userID: String?) {
        self.userID = userID
        _userAccentColor = Default(.userAccentColor(userID: userID ?? "default"))
    }

    private var theme: AppTheme.Value {
        AppTheme.Value(appearance: .dark, accentColor: userID == nil ? .jellyfinPurple : userAccentColor)
    }

    @ContentBuilder
    func body(content: Content) -> some View {
        content
            .background {
                ThemeWindowBridge()
            }
            .environment(\.theme, theme)
            .transformEnvironment(\.colorScheme) { colorScheme in
                switch theme.appearance {
                case .system:
                    break
                case .dark:
                    colorScheme = .dark
                case .light:
                    colorScheme = .light
                }
            }
    }
}

private struct ThemeWindowBridge: UIViewRepresentable {

    @AppTheme
    private var theme

    func makeUIView(context: Context) -> ThemeView {
        let view = ThemeView()
        view.isUserInteractionEnabled = false
        view.theme = theme
        return view
    }

    func updateUIView(_ uiView: ThemeView, context: Context) {
        uiView.theme = theme
    }

    final class ThemeView: UIView {

        var theme = AppTheme.Value() {
            didSet { applyTheme() }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            applyTheme()
        }

        private func applyTheme() {
            guard let window else { return }

            if window.overrideUserInterfaceStyle != theme.appearance.style {
                window.overrideUserInterfaceStyle = theme.appearance.style
            }

            let accentColor = UIColor(theme.accentColor)

            if window.tintColor != accentColor {
                window.tintColor = accentColor
            }
        }
    }
}
