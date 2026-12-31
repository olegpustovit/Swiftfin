//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import JellyfinAPI
import SwiftUI

struct ItemInformationGroup: ContentGroup {

    let id: String
    @SharedBaseItem
    var item: BaseItemDto

    @ContentBuilder
    func body(with viewModel: Empty) -> some View {
        Information(item: item)
    }

    private struct Information: View {

        @Router
        private var router
        @SharedBaseItem
        var item: BaseItemDto

        @ContentBuilder
        private func card(_ title: String, value: String, action: @escaping () -> Void) -> some View {
            Button(action: action) {
                VStack(alignment: .leading, spacing: 16) {
                    Text(title).font(.headline).foregroundStyle(.secondary)
                    Text(value).font(.callout).lineLimit(4)
                }
                .frame(maxWidth: .infinity, minHeight: 170, alignment: .topLeading)
                .padding(28)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
            }
            .buttonStyle(.card)
        }

        @ContentBuilder
        var body: some View {
            ContentGroupSection {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 28), count: 4), spacing: 28) {
                    if let genres = item.itemGenres, let first = genres.first {
                        card(L10n.genres, value: genres.map(\.displayTitle).joined(separator: ", ")) {
                            router.route(to: .contentGroup(provider: ItemTypeContentGroupProvider(
                                itemTypes: [.movie, .series],
                                parent: BaseItemDto(name: first.displayTitle),
                                environment: .init(filters: .init(genres: [first]))
                            )))
                        }
                    }
                    if let studios = item.studios, let first = studios.first {
                        card(L10n.studios, value: studios.map(\.displayTitle).joined(separator: ", ")) {
                            router.route(to: .contentGroup(provider: ItemTypeContentGroupProvider(
                                itemTypes: [.movie, .series],
                                parent: BaseItemDto(id: first.id, name: first.displayTitle, type: .studio)
                            )))
                        }
                    }
                    if let source = item.mediaSources?.first {
                        let audio = source.mediaStreams?.filter { $0.type == .audio } ?? []
                        let subtitles = source.mediaStreams?.filter { $0.type == .subtitle } ?? []
                        if audio.isNotEmpty {
                            card(L10n.audio, value: audio.compactMap(\.displayTitle).joined(separator: ", ")) {
                                router.route(to: .mediaSourceInfo(source: source))
                            }
                        }
                        if subtitles.isNotEmpty {
                            card(L10n.subtitles, value: subtitles.compactMap(\.displayTitle).joined(separator: ", ")) {
                                router.route(to: .mediaSourceInfo(source: source))
                            }
                        }
                    }
                }
                .edgePadding(.horizontal)
            } header: {
                Text(L10n.information).font(.title2.bold()).edgePadding(.horizontal)
            }
            .focusSection()
        }
    }
}
