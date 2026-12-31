//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Combine
import Observation
import SwiftUI

@propertyWrapper
struct Toaster: DynamicProperty {

    @Environment(ToastProxy.self)
    private var toastProxy

    var wrappedValue: ToastProxy {
        toastProxy
    }
}

@MainActor
@Observable
class ToastProxy {

    var isPresenting: Bool = false

    private(set) var systemName: String?

    private(set) var title: Text = Text(String.empty)

    private let pokeTimer = PokeIntervalTimer(defaultInterval: 2)
    private var pokeCancellable: AnyCancellable?

    init() {
        pokeCancellable = pokeTimer
            .sink { [weak self] in
                self?.dismiss()
            }
    }

    func present(_ title: String, systemName: String? = nil) {
        UIAccessibility.post(notification: .announcement, argument: title)

        present(Text(title), systemName: systemName)
    }

    func present(_ title: Text, systemName: String? = nil) {
        self.title = title
        self.systemName = systemName

        poke(equalsPrevious: title == self.title)
    }

    private func poke(equalsPrevious: Bool) {
        withAnimation(.easeInOut(duration: 0.2)) {
            isPresenting = true
        }

        pokeTimer.poke()
    }

    func dismiss() {
        withAnimation(.easeInOut(duration: 0.2)) {
            isPresenting = false
        }
    }
}
