//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import CollectionHStack
import Nuke
import SwiftUI

struct PosterHStack<
    Data: Collection
>: View where Data.Element: Poster, Data.Index == Int {

    @AdaptiveLayout
    private var viewLayout

    @Environment(\.self)
    private var environment
    @LazyState
    private var prefetcher = ImagePrefetcher(pipeline: .Swiftfin.posters)

    let elements: Data
    let displayType: PosterDisplayType
    let size: PosterDisplayType.Size
    var seeAll: (() -> Void)?
    let action: (Data.Element, Namespace.ID) -> Void

    private enum CellID: Hashable {

        case item(Data.Element.ID)
        case seeAll
    }

    private struct Cell: Identifiable {

        let id: CellID
        let item: Data.Element?
    }

    private var cells: [Cell] {
        var cells = elements.map { Cell(id: .item($0.id), item: $0) }
        if seeAll != nil {
            cells.append(Cell(id: .seeAll, item: nil))
        }
        return cells
    }

    private func prefetchURLs(_ cells: [Cell]) -> [URL] {
        cells.compactMap(\.item).flatMap { item in
            item.imageSources(for: displayType, size: size, environment: item.resolveEnvironment(environment))
                .prefix(2)
                .compactMap(\.url)
        }
    }

    private var layout: CollectionHStackLayout {
        .grid(
            columns: displayType == .landscape ? 5 : 7,
            rows: 1,
            columnTrailingInset: 0
        )
    }

    @ContentBuilder
    var body: some View {
        CollectionHStack(
            uniqueElements: cells,
            layout: layout
        ) { cell in
            if let item = cell.item {
                PosterButton(
                    item: item,
                    displayType: displayType,
                    size: size
                ) { namespace in
                    action(item, namespace)
                }
            } else {
                Button(action: { seeAll?() }) {
                    VStack(spacing: 16) {
                        Image(systemName: "arrow.right.circle").font(.largeTitle)
                        Text(L10n.seeAll).font(.headline)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .posterAspectRatio(displayType, contentMode: .fit)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.borderless)
                .buttonBorderShape(.roundedRectangle)
                .accessibilityIdentifier("seeAll")
            }
        }
        .clipsToBounds(false)
        .insets(horizontal: viewLayout.edgePadding)
        .itemSpacing(viewLayout.itemSpacing)
        .scrollBehavior(.continuousLeadingEdge)
        .contentInsetAdjustmentBehavior(.never)
        .onPrefetchingElements { cells in prefetcher.startPrefetching(with: prefetchURLs(cells)) }
        .onCancelPrefetchingElements { cells in prefetcher.stopPrefetching(with: prefetchURLs(cells)) }
        .withViewContext(.isThumb)
        .onDisappear { prefetcher.stopPrefetching() }
    }
}
