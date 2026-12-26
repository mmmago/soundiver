import Foundation

/// A connection to another program of this Mac, that answers each line with one.
final class LineSocket {
    enum Failure: Error { case noAnswer, lost }

    private let socket: Int32

    /// nil: nothing listens there.
    init?(port: Int) {
        socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard socket >= 0 else { return nil }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(UInt16(port).bigEndian)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard connected == 0 else { return nil }
        var noSignal: Int32 = 1
        setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
    }

    deinit { if socket >= 0 { close(socket) } }

    /// The answer to `line`, both without the end of the line.
    func exchange(_ line: Data, timeout: Duration) throws(Failure) -> Data {
        let line = Array(line) + [0x0A]
        var sent = 0
        while sent < line.count {
            let count = line.withUnsafeBytes { write(socket, $0.baseAddress! + sent, line.count - sent) }
            guard count > 0 else { throw .lost }
            sent += count
        }
        var limit = timeval(tv_sec: Int(timeout.components.seconds), tv_usec: 0)
        setsockopt(socket, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        var answer = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = read(socket, &buffer, buffer.count)
            guard count > 0 else { throw count < 0 && errno == EAGAIN ? .noAnswer : .lost }
            // Only looked for in what just came: some answers are long.
            if let end = buffer[..<count].firstIndex(of: 0x0A) { return answer + buffer[..<end] }
            answer.append(contentsOf: buffer[..<count])
        }
    }
}
