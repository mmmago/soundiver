import Foundation
import SDPlatform

/// The little of HTTP/2 that a gRPC call to this computer needs: one connection, one call at a time. Blocks its thread.
final class HTTP2Connection: @unchecked Sendable {
    struct Answer { var headers: [String: String] = [:], body: [UInt8] = [] }
    enum Failure: Error { case notListening, lost, noAnswer, refused(UInt32) }

    private let socket: OpaquePointer
    private var received: [UInt8] = []
    private var stream: UInt32 = 1
    /// What the other side has room for: in all, and at first for a call.
    private var window = 65535, firstWindow = 65535
    private var largestFrame = 16384
    private let authority: String

    init(port: Int) throws {
        guard let socket = sd_socket_open(Int32(port)) else { throw Failure.notListening }
        self.socket = socket
        authority = "127.0.0.1:\(port)"
        // No table of headers to keep, and all the room it wants for its answers.
        let settings = [(1, 0), (2, 0), (4, Int(Int32.max))].flatMap { Self.bytes($0.0, 2) + Self.bytes($0.1, 4) }
        try write(Array("PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n".utf8) + Self.frame(4, 0, 0, settings) + Self.frame(8, 0, 0, Self.bytes(Int(Int32.max) - 65535, 4)))
    }

    deinit { sd_socket_close(socket) }

    func post(_ path: String, _ body: [UInt8], timeout: Double) throws -> Answer {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        let id = stream
        stream += 2
        let headers = [(":method", "POST"), (":scheme", "http"), (":path", path), (":authority", authority), ("content-type", "application/grpc"), ("te", "trailers"),
                       ("grpc-timeout", "\(Int(timeout * 1000))m")]
        try write(Self.frame(1, 4, id, headers.flatMap { [0] + Self.text($0.0) + Self.text($0.1) }))
        var answer = Answer(), sent = 0, room = firstWindow, block: [UInt8] = []
        var isOver = false
        while !isOver {
            // As much as it has room for, then what it says.
            while sent < body.count || (body.isEmpty && sent == 0) {
                let count = min(body.count - sent, largestFrame, window, room)
                guard count > 0 || body.isEmpty else { break }
                let isLast = sent + count == body.count
                try write(Self.frame(0, isLast ? 1 : 0, id, Array(body[sent..<sent + count])))
                sent += count
                window -= count
                room -= count
                if body.isEmpty { sent = 1 }
            }
            let (kind, flags, about, content) = try read(until: deadline)
            switch kind {
            case 0 where about == id:
                answer.body += flags & 8 != 0 ? Self.withoutPadding(content) : content
                isOver = flags & 1 != 0
                // The room taken is given back.
                if !content.isEmpty { try write(Self.frame(8, 0, 0, Self.bytes(content.count, 4)) + (isOver ? [] : Self.frame(8, 0, id, Self.bytes(content.count, 4)))) }
            case 1 where about == id, 9 where about == id:
                var part = content[...]
                if kind == 1 {
                    if flags & 8 != 0 { part = Self.withoutPadding(content)[...] }
                    if flags & 0x20 != 0 { part = part.dropFirst(5) }
                    if flags & 1 != 0 { endsWithHeaders = true }
                }
                block += part
                if flags & 4 != 0 {
                    for (name, value) in try HeaderBlock.fields(block) { answer.headers[name] = value }
                    block = []
                    isOver = endsWithHeaders
                    endsWithHeaders = false
                }
            case 3 where about == id: throw Failure.refused(Self.number(content[...]))
            case 4 where flags & 1 == 0:
                for start in stride(from: 0, to: content.count - 5, by: 6) {
                    let value = Int(Self.number(content[(start + 2)..<(start + 6)]))
                    switch Self.number(content[start..<(start + 2)]) {
                    case 4: room += value - firstWindow; firstWindow = value
                    case 5: largestFrame = value
                    default: break
                    }
                }
                try write(Self.frame(4, 1, 0, []))
            case 6 where flags & 1 == 0: try write(Self.frame(6, 1, 0, content))
            case 7: throw Failure.lost
            case 8:
                let more = Int(Self.number(content[...]) & 0x7FFF_FFFF)
                if about == 0 { window += more } else if about == id { room += more }
            default: break
            }
        }
        return answer
    }
    private var endsWithHeaders = false

    // MARK: Frames

    private func write(_ bytes: [UInt8]) throws { guard sd_socket_write(socket, bytes, Int32(bytes.count)) else { throw Failure.lost } }

    private func read(until deadline: Double) throws -> (kind: UInt8, flags: UInt8, stream: UInt32, content: [UInt8]) {
        try fill(9, until: deadline)
        let length = Int(Self.number(received[..<3]))
        try fill(9 + length, until: deadline)
        defer { received.removeFirst(9 + length) }
        return (received[3], received[4], Self.number(received[5..<9]) & 0x7FFF_FFFF, Array(received[9..<9 + length]))
    }

    private func fill(_ count: Int, until deadline: Double) throws {
        while received.count < count {
            let left = deadline - ProcessInfo.processInfo.systemUptime
            guard left > 0 else { throw Failure.noAnswer }
            let got = withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 65536) { room in
                let got = sd_socket_read(socket, room.baseAddress!, 65536, Int32(max(1, left * 1000)))
                if got > 0 { received += room[..<Int(got)] }
                return got
            }
            guard got > 0 else { throw got < 0 ? Failure.noAnswer : Failure.lost }
        }
    }

    private static func frame(_ kind: UInt8, _ flags: UInt8, _ stream: UInt32, _ content: [UInt8]) -> [UInt8] { bytes(content.count, 3) + [kind, flags] + bytes(Int(stream), 4) + content }
    private static func bytes(_ value: Int, _ count: Int) -> [UInt8] { (0..<count).map { UInt8(truncatingIfNeeded: value >> ((count - 1 - $0) * 8)) } }
    private static func number(_ bytes: ArraySlice<UInt8>) -> UInt32 { bytes.reduce(0) { $0 << 8 | UInt32($1) } }
    /// Its length then its letters, as they are.
    private static func text(_ text: String) -> [UInt8] { HeaderBlock.length(text.utf8.count) + Array(text.utf8) }
    private static func withoutPadding(_ content: [UInt8]) -> [UInt8] { content.isEmpty ? [] : Array(content.dropFirst().dropLast(Int(content[0]))) }
}
