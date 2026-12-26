import Foundation

/// A temporary file without a name: nothing is left of it once it's closed, or the app quits, even in a crash. Opened when it's first used.
final class NamelessFile {
    private var descriptor: Int32 = -1

    deinit { if descriptor >= 0 { close(descriptor) } }

    private var isOpen: Bool {
        if descriptor >= 0 { return true }
        let path = URL.temporaryDirectory.appending(path: "SoundiverSampler-\(UUID().uuidString).recording").path(percentEncoded: false)
        descriptor = open(path, O_RDWR | O_CREAT | O_EXCL, 0o600)
        if descriptor >= 0 { unlink(path) }
        return descriptor >= 0
    }

    func write(_ bytes: UnsafeRawPointer, _ size: Int, at offset: Int) -> Bool { isOpen && pwrite(descriptor, bytes, size, off_t(offset)) == size }
    func read(_ bytes: UnsafeMutableRawPointer, _ size: Int, at offset: Int) -> Bool { isOpen && pread(descriptor, bytes, size, off_t(offset)) == size }
}
