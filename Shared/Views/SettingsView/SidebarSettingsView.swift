//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import FactoryKit
import JellyfinAPI
import SwiftUI

struct SidebarSettingsView: View {

    @Injected(\.currentUserSession)
    private var session
    @AppStorage("shell.libraryCustomization")
    private var customizationData = Data()
    @State
    private var libraries: [BaseItemDto] = []
    @State
    private var error: Error?

    private var preferences: SidebarPreferences {
        .init(data: customizationData)
    }

    private var ordered: [BaseItemDto] {
        preferences.applying(to: libraries, includingHidden: true)
    }

    private func move(_ id: String, by distance: Int) {
        var preferences = preferences
        var ids = ordered.compactMap(\.id)
        guard let index = ids.firstIndex(of: id), ids.indices.contains(index + distance) else { return }

        ids.swapAt(index, index + distance)
        preferences.order = ids
        customizationData = preferences.data
    }

    private func load() async {
        do {
            guard let session else { throw UserSessionError.missingCurrentSession }

            let response = try await session.send(Paths.getUserViews(parameters: .init(userID: session.user.id)))
            libraries = response.value.items ?? []
        } catch { self.error = error }
    }

    @ContentBuilder
    var body: some View {
        Form(systemImage: "square.stack.fill") {
            Section(L10n.library) {
                ForEach(Array(ordered.enumerated()), id: \.element.id) { index, library in
                    if let id = library.id {
                        Toggle(library.displayTitle, isOn: Binding(
                            get: { !preferences.hidden.contains(id) },
                            set: { visible in
                                var updated = preferences
                                if visible {
                                    updated.hidden.remove(id)
                                } else {
                                    updated.hidden.insert(id)
                                }
                                customizationData = updated.data
                            }
                        ))
                        HStack {
                            Button(L10n.moveUp, systemImage: "arrow.up") { move(id, by: -1) }.disabled(index == 0)
                            Button(L10n.moveDown, systemImage: "arrow.down") { move(id, by: 1) }.disabled(index == ordered.count - 1)
                        }
                    }
                }
            }
            Section {
                Button(L10n.reset) { customizationData = SidebarPreferences().data }
            }
        }
        .navigationTitle(L10n.libraries)
        .task { await load() }
        .errorMessage($error)
    }
}
