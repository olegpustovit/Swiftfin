//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Foundation
import Observation

@MainActor
protocol _StoredValueObservable<Value>: AnyObject {

    associatedtype Value: Storable

    var key: StoredValues.Key<Value> { get }

    var value: Value { get set }

    func observe()
}

@MainActor
@Observable
final class _GenericStoredValueObservation<Value: Storable> {

    private let key: StoredValues.Key<Value>
    @ObservationIgnored
    private var observable: (any _StoredValueObservable<Value>)!

    private var revision: UInt64 = 0

    func matches(_ other: StoredValues.Key<Value>) -> Bool {
        guard key.ownerID.isNotEmpty, key.name.isNotEmpty else { return key === other }

        return key.ownerID == other.ownerID && key.name == other.name && key.field == other.field
    }

    var value: Value {
        get {
            _ = revision
            return observable.value
        }
        set {
            observable.value = newValue
            revision &+= 1
        }
    }

    init(_ key: StoredValues.Key<Value>) {
        self.key = key
        self.observable = nil

        switch key.storage {
        case .defaults:
            observable = DefaultsObservable<Value>(key) { [weak self] in
                self?.revision &+= 1
            }

        case .sql:
            observable = SQLObservable<Value>(key) { [weak self] in
                self?.revision &+= 1
            }
        }

        observable.observe()
    }
}
