import WinSDK

/// A lock with what it protects, as Apple's: Windows' slim lock. The thread of the sound only ever tries it.
public final class OSAllocatedUnfairLock<State>: @unchecked Sendable {
    private let handle: UnsafeMutablePointer<SRWLOCK>
    private var state: State

    public init(uncheckedState: State) {
        state = uncheckedState
        handle = .allocate(capacity: 1)
        handle.initialize(to: SRWLOCK())
        InitializeSRWLock(handle)
    }
    public convenience init(initialState: State) where State: Sendable { self.init(uncheckedState: initialState) }
    deinit { handle.deallocate() }

    public func lock() { AcquireSRWLockExclusive(handle) }
    public func unlock() { ReleaseSRWLockExclusive(handle) }
    public func lockIfAvailable() -> Bool { TryAcquireSRWLockExclusive(handle) != 0 }

    public func withLockUnchecked<R>(_ body: (inout State) throws -> R) rethrows -> R {
        lock()
        defer { unlock() }
        return try body(&state)
    }
    public func withLock<R: Sendable>(_ body: @Sendable (inout State) throws -> R) rethrows -> R { try withLockUnchecked(body) }
    public func withLockIfAvailableUnchecked<R>(_ body: (inout State) throws -> R) rethrows -> R? {
        guard lockIfAvailable() else { return nil }
        defer { unlock() }
        return try body(&state)
    }
    public func withLockIfAvailable<R: Sendable>(_ body: @Sendable (inout State) throws -> R) rethrows -> R? { try withLockIfAvailableUnchecked(body) }
}

extension OSAllocatedUnfairLock where State == Void {
    public convenience init() { self.init(uncheckedState: ()) }
    public func withLockUnchecked<R>(_ body: () throws -> R) rethrows -> R { try withLockUnchecked { (_: inout Void) in try body() } }
    public func withLock<R: Sendable>(_ body: @Sendable () throws -> R) rethrows -> R { try withLockUnchecked { (_: inout Void) in try body() } }
    public func withLockIfAvailableUnchecked<R>(_ body: () throws -> R) rethrows -> R? { try withLockIfAvailableUnchecked { (_: inout Void) in try body() } }
    public func withLockIfAvailable<R: Sendable>(_ body: @Sendable () throws -> R) rethrows -> R? { try withLockIfAvailableUnchecked { (_: inout Void) in try body() } }
}
