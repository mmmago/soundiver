import Foundation
import SDPlatform
import SoundiverKit

/// A connection to another program of this computer, that answers each line with one.
final class LineSocket {
    enum Failure: Error { case noAnswer, lost }

    private let socket: OpaquePointer

    /// nil: nothing listens there.
    init?(port: Int) {
        guard let socket = sd_socket_open(Int32(port)) else { return nil }
        self.socket = socket
    }

    deinit { sd_socket_close(socket) }

    /// The answer to `line`, both without the end of the line.
    func exchange(_ line: Data, timeout: Duration) throws(Failure) -> Data {
        let line = Array(line) + [0x0A]
        guard sd_socket_write(socket, line, Int32(line.count)) else { throw .lost }
        var answer = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = Int(sd_socket_read(socket, &buffer, Int32(buffer.count), Int32(timeout.components.seconds * 1000)))
            guard count > 0 else { throw count < 0 ? .noAnswer : .lost }
            if let end = buffer[..<count].firstIndex(of: 0x0A) { return answer + buffer[..<end] }
            answer.append(contentsOf: buffer[..<count])
        }
    }
}
