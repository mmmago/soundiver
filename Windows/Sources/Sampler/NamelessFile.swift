import SDPlatform
import SoundiverKit

/// A temporary file: nothing is left of it once it's closed, or the app quits, even in a crash. Opened when it's first used.
final class NamelessFile {
    private var file: UnsafeMutableRawPointer?

    deinit { if let file { sd_nameless_file_close(file) } }

    private var isOpen: Bool {
        if file == nil { file = sd_nameless_file() }
        return file != nil
    }

    func write(_ bytes: UnsafeRawPointer, _ size: Int, at offset: Int) -> Bool { isOpen && sd_nameless_file_write(file, bytes, Int64(size), Int64(offset)) }
    func read(_ bytes: UnsafeMutableRawPointer, _ size: Int, at offset: Int) -> Bool { isOpen && sd_nameless_file_read(file, bytes, Int64(size), Int64(offset)) }
}
