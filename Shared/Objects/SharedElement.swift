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
@Observable
private final class SharedHandleObservation {

    var revision = 0
}

@MainActor
protocol SharedHandle {

    associatedtype Value

    static func resolve(_ value: Value) -> Self

    var value: Value? { get }

    var snapshot: Value { get }
}

@MainActor
@propertyWrapper
struct SharedElement<Handle: SharedHandle> {

    private let observation = SharedHandleObservation()
    private nonisolated(unsafe) var handle: Handle

    init(wrappedValue: Handle.Value) {
        handle = Handle.resolve(wrappedValue)
    }

    var wrappedValue: Handle.Value {
        get { _ = observation.revision
            return handle.snapshot
        }
        set { handle = Handle.resolve(newValue)
            observation.revision &+= 1
        }
    }

    var projectedValue: Handle {
        get { _ = observation.revision
            return handle
        }
        set { handle = newValue
            observation.revision &+= 1
        }
    }
}

extension SharedElement: Equatable where Handle: Equatable {

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.handle == rhs.handle
    }
}

extension SharedElement: Hashable where Handle: Hashable {

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(handle)
    }
}

@MainActor
@propertyWrapper
struct OptionalSharedElement<Handle: SharedHandle> {

    private let observation = SharedHandleObservation()
    private var handle: Handle?

    init(wrappedValue: Handle.Value?) {
        handle = wrappedValue.map { Handle.resolve($0) }
    }

    var wrappedValue: Handle.Value? {
        get { _ = observation.revision
            return handle?.value
        }
        set { handle = newValue.map { Handle.resolve($0) }
            observation.revision &+= 1
        }
    }

    var projectedValue: Handle? {
        get { _ = observation.revision
            return handle
        }
        set { handle = newValue
            observation.revision &+= 1
        }
    }
}

@MainActor
@propertyWrapper
struct SharedCollection<Handle: SharedHandle> {

    private let observation = SharedHandleObservation()
    private nonisolated(unsafe) var handles: [Handle]

    init(wrappedValue: [Handle.Value]) {
        handles = wrappedValue.map { Handle.resolve($0) }
    }

    var wrappedValue: [Handle.Value] {
        get { _ = observation.revision
            return handles.compactMap(\.value)
        }
        set { handles = newValue.map { Handle.resolve($0) }
            observation.revision &+= 1
        }
    }
}

extension SharedCollection: Equatable where Handle: Equatable {

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.handles == rhs.handles
    }
}

extension SharedCollection: Hashable where Handle: Hashable {

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(handles)
    }
}
