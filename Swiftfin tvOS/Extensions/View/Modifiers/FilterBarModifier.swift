//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Defaults
import SwiftUI

struct FilterBarModifier: ViewModifier {

    @AdaptiveLayout
    private var viewLayout

    @Default(.Customization.Library.letterPickerOrientation)
    private var letterPickerOrientation

    @FocusState
    private var focusedFilter: FilterTrack.FocusTarget?

    let types: [ItemFilterType]
    let viewModel: FilterViewModel

    @ContentBuilder
    private var filters: some View {
        let availableTypes = viewModel.availableFilterTypes(from: types)
        ScrollView(.horizontal) {
            HStack(spacing: 20) {
                FilterTrack(focus: $focusedFilter, types: availableTypes, viewModel: viewModel, style: .regular)
            }
            .padding(.horizontal, viewLayout.edgePadding)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .frame(height: FilterTrack.metrics(for: viewLayout).minimumHeight + 24)
        .coordinatedFocusScope(
            $focusedFilter,
            values: availableTypes.map(FilterTrack.FocusTarget.filter)
                .appending(.options, if: viewModel.hasFilterOptions)
        )
    }

    @ContentBuilder
    func body(content: Content) -> some View {
        if types.isEmpty {
            content
        } else {
            content
                .focusSection()
                .safeAreaInset(edge: .top, alignment: .leading, spacing: 0) {
                    filters.coordinatedFocus(.secondary)
                }
        }
    }
}
