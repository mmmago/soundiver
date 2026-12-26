import SDPlatform
import SoundiverKit

/// Memory that several processes share by its name, and a clock that they share too. It goes with the last one that has it open.
final class SharedMemory {
    let memory: UnsafeMutableRawPointer
    private let mapping: UnsafeMutableRawPointer

    /// Made by the first one that asks for it, all zeros. nil when Windows refuses it.
    init?(name: String, bytes: Int) {
        var memory: UnsafeMutableRawPointer?
        guard let mapping = name.withWide({ sd_shared_memory($0, Int64(bytes), &memory) }), let memory else { return nil }
        self.mapping = mapping
        self.memory = memory
    }

    deinit { sd_shared_memory_close(mapping, memory) }

    static func remove(_ name: String) {}

    static var now: UInt64 { sd_ticks() }
    static let ticksPerSecond = sd_ticks_per_second()
}
