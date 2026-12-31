//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import JellyfinAPI
import SwiftUI

struct AboutAppView: View {

    @AdaptiveLayout
    private var viewLayout

    @Router
    private var router

    @ContentBuilder
    var body: some View {
        Form(image: .jellyfinBlobBlue) {
            if !viewLayout.isLarge {
                Section {
                    VStack(alignment: .center, spacing: 10) {
                        Image(.jellyfinBlobBlue)
                            .resizable()
                            .aspectRatio(1, contentMode: .fit)
                            .frame(height: 150)

                        Text(verbatim: "Swiftfin")
                            .fontWeight(.semibold)
                            .font(.title2)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
            }

            Section {
                #if DEBUG
                // swiftlint:disable:next hard_coded_display_string
                LabeledContent(
                    "Branch",
                    value: UIApplication.gitBranch ?? .emptyDash
                )
                #else
                LabeledContent(
                    L10n.version,
                    value: "\(UIApplication.appVersion ?? .emptyDash) (\(UIApplication.bundleVersion ?? .emptyDash))"
                )
                #endif

                ChevronButton(
                    L10n.settings,
                    systemName: "gearshape.fill",
                    external: true
                ) {
                    Task { try? await SystemSettings.application.open() }
                }
            }

            Section {
                // tvOS cannot open generic web links
            }
        }
        .navigationTitle(L10n.aboutApp)
    }
}
