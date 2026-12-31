//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Observation
import SwiftUI

/// Retains selection state while writing changes through the supplied binding.
@Observable
class ObservableValueBox<Wrapped> {

    var value: Wrapped {
        didSet { source?.wrappedValue = value }
    }

    @ObservationIgnored
    private var source: Binding<Wrapped>?

    init(source: Binding<Wrapped>) {
        self.source = source
        self.value = source.wrappedValue
    }

    init(initialValue: Wrapped) {
        self.value = initialValue
    }
}
