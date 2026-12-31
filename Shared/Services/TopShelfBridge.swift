//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Logging
import TVServices

@MainActor
enum TopShelfBridge {

    private static var saved: TopShelfAccount?

    static func update(session: UserSession?) {
        guard let session else {
            saved = nil
            TopShelfAccount.clear()
            TVTopShelfContentProvider.topShelfContentDidChange()
            return
        }

        let account = TopShelfAccount(
            serverURL: session.server.effectiveServerURL,
            serverID: session.server.id,
            userID: session.user.id,
            token: session.user.accessToken,
            hiddenIDs: StoredValues[.User.hiddenUpNextIDs]
        )
        if saved != account {
            do {
                try account.save()
                saved = account
            } catch {
                Logger.swiftfin().warning("Unable to update Top Shelf credentials: \(error.localizedDescription)")
            }
        }
        TVTopShelfContentProvider.topShelfContentDidChange()
    }
}
