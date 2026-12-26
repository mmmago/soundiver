import Darwin

/// Memory that several processes share by its name, and a clock that they share too.
final class SharedMemory {
    let memory: UnsafeMutableRawPointer
    private let bytes: Int

    /// Made by the first one that asks for it, all zeros. nil when the Mac refuses it.
    init?(name: String, bytes: Int) {
        // `shm_open` takes a variable number of arguments, which Swift can't call.
        let file = SDOpenSharedMemory(name)
        guard file >= 0 else { return nil }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0 else { return nil }
        // Its size can only be set once: by the first one there. The other may have done it meanwhile.
        if info.st_size == 0 { ftruncate(file, off_t(bytes)) }
        guard fstat(file, &info) == 0, info.st_size >= bytes, let memory = mmap(nil, bytes, PROT_READ | PROT_WRITE, MAP_SHARED, file, 0), memory != MAP_FAILED else { return nil }
        self.memory = memory
        self.bytes = bytes
    }

    deinit { munmap(memory, bytes) }

    static func remove(_ name: String) { shm_unlink(name) }

    static var now: UInt64 { mach_absolute_time() }
    static let ticksPerSecond: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return 1e9 * Double(info.denom) / Double(info.numer)
    }()
}
