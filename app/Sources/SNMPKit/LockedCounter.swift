import Foundation
import os

final class LockedCounter: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: Int.random(in: 1...0x3FFF_FFFF))

    func next() -> Int {
        state.withLock { value in
            value = value >= 0x7FFF_FFF0 ? 1 : value + 1
            return value
        }
    }
}
