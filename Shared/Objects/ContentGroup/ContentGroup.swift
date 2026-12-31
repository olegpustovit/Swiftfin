//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import SwiftUI

// TODO: Relax `WithRefresh` requirement?

typealias ContentGroupBuilder = ArrayBuilder<any ContentGroup>

@MainActor
protocol ContentGroup<ViewModel>: Identifiable, GroupModelRetention where ViewModel: WithRefresh {

    associatedtype Body: View

    var id: String { get }
    var viewModel: ViewModel { get set }
    var _shouldBeResolved: Bool { get }

    @ContentBuilder
    func body(with viewModel: ViewModel) -> Body
}

extension ContentGroup {

    var _shouldBeResolved: Bool {
        true
    }
}

extension ContentGroup where ViewModel == Empty {

    var viewModel: Empty {
        get { .init() }
        set {}
    }
}
