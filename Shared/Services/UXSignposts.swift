//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import OSLog

/// Instruments milestones contain no server addresses, tokens or title metadata.
@MainActor
enum UXSignposts {

    static let poster = OSSignposter(subsystem: "com.microapps.swiftfinx", category: "UX")
}
