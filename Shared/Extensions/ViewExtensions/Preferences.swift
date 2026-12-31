//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import SwiftUI

extension View {

    @ContentBuilder
    func pressCommands(@ArrayBuilder<PressCommandAction> _ commands: () -> [PressCommandAction]) -> some View {
        preference(key: PressCommandsPreferenceKey.self, value: commands())
    }

    /// - Important: This does nothing on tvOS.
    @ContentBuilder
    func supportedOrientations(_ supportedOrientations: UIInterfaceOrientationMask) -> some View {
        self
    }
}
