import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2

/// Pro Tools' scripting interface (PTSL): a local gRPC service with a single method, that takes and returns JSON.
struct PTSLClient: Sendable {
    enum Command: Int, Sendable {
        case getTrackList = 3
        case getSessionSampleRate = 35, getSessionBitDepth = 36, getSessionInterleavedState = 37
        case registerConnection = 70
        case selectTracksByName = 73, setTimelineSelection = 81
        case importAudioToClipList = 123, spotClipsByID = 124
        case getEditSelection = 131
    }

    private let client: GRPCClient<HTTP2ClientTransport.Posix>
    private let sessionID: String

    private struct Registration: Decodable { let session_id: String }

    /// Always this one in Pro Tools. The tests use another, to never reach a session that is open.
    static var port: Int { UserDefaults.standard.object(forKey: "ptslPort") == nil ? 31416 : UserDefaults.standard.integer(forKey: "ptslPort") }

    /// Connects, runs `body` and disconnects.
    static func connect<Result: Sendable>(port: Int = port, _ body: @Sendable (PTSLClient) async throws -> Result) async throws -> Result {
        do {
            let transport = try HTTP2ClientTransport.Posix(target: .ipv4(address: "127.0.0.1", port: port), transportSecurity: .plaintext)
            return try await withGRPCClient(transport: transport) { client in
                let registration: Registration = try await PTSLClient(client: client, sessionID: "")
                    .send(.registerConnection, ["company_name": "mago", "application_name": "Soundiver"])
                return try await body(PTSLClient(client: client, sessionID: registration.session_id))
            }
        } catch let error as RPCError {
            throw error.code == .unavailable ? SpotError.notRunning : SpotError.refused(error.message)
        }
    }

    func send<Response: Decodable>(_ command: Command, _ body: [String: Any] = [:], timeout: Duration = .seconds(15)) async throws -> Response {
        let response = try await exchange(command, body, timeout: timeout)
        return try JSONDecoder().decode(Response.self, from: Data(response.body.utf8))
    }

    func send(_ command: Command, _ body: [String: Any]) async throws {
        _ = try await exchange(command, body, timeout: .seconds(60))
    }

    private func exchange(_ command: Command, _ body: [String: Any], timeout: Duration) async throws -> Response {
        let json = body.isEmpty ? "" : String(decoding: try JSONSerialization.data(withJSONObject: body), as: UTF8.self)
        let request = Request(command: command.rawValue, sessionID: sessionID, body: json)
        var options = CallOptions.defaults
        options.waitForReady = false
        options.timeout = timeout
        let response = try await client.unary(
            request: ClientRequest(message: request),
            descriptor: MethodDescriptor(fullyQualifiedService: "ptsl.PTSL", method: "SendGrpcRequest"),
            serializer: RequestSerializer(), deserializer: ResponseDeserializer(), options: options
        ) { try $0.message }
        // 3 is "completed". Errors come along with warnings and notices.
        guard response.status == 3 else { throw Self.error(from: response.error) }
        return response
    }

    private static func error(from json: String) -> SpotError {
        struct Errors: Decodable {
            struct Item: Decodable { let command_error_type: String?, command_error_message: String?, is_warning: Bool? }
            let errors: [Item]
        }
        let errors = (try? JSONDecoder().decode(Errors.self, from: Data(json.utf8)))?.errors ?? []
        if errors.contains(where: { $0.command_error_type?.hasSuffix("NoOpenedSession") == true }) { return .noSession }
        let message = errors.filter { $0.is_warning != true }.compactMap(\.command_error_message).joined(separator: " ")
        return .refused(message.isEmpty ? "no reason given" : message)
    }

    // MARK: Messages
    // Only a few fields matter, so they are written and read by hand rather than generated from Avid's definitions.

    private struct Request: Sendable { let command: Int, sessionID: String, body: String }
    private struct Response: Sendable { var status = 0, body = "", error = "" }

    private struct RequestSerializer: MessageSerializer {
        func serialize<Bytes: GRPCContiguousBytes>(_ message: Request) throws -> Bytes {
            var header = ProtobufWriter()
            header.write(2, message.command)
            header.write(3, 2025)
            header.write(4, message.sessionID)
            header.write(5, 6)
            var request = ProtobufWriter()
            request.write(1, header.bytes)
            request.write(2, message.body)
            return Bytes(request.bytes)
        }
    }

    private struct ResponseDeserializer: MessageDeserializer {
        func deserialize<Bytes: GRPCContiguousBytes>(_ bytes: Bytes) throws -> Response {
            var response = Response()
            for field in try ProtobufReader.fields(bytes.withUnsafeBytes { Array($0) }) {
                switch (field.number, field.value) {
                case (1, .bytes(let header)):
                    for case (3, .varint(let status)) in try ProtobufReader.fields(header) { response.status = Int(status) }
                case (2, .bytes(let body)): response.body = String(decoding: body, as: UTF8.self)
                case (3, .bytes(let error)): response.error = String(decoding: error, as: UTF8.self)
                default: break
                }
            }
            return response
        }
    }
}

struct ProtobufWriter {
    private(set) var bytes: [UInt8] = []

    mutating func write(_ field: Int, _ value: Int) {
        guard value != 0 else { return }
        varint(UInt64(field << 3))
        varint(UInt64(value))
    }

    mutating func write(_ field: Int, _ value: String) { write(field, Array(value.utf8)) }

    mutating func write(_ field: Int, _ value: [UInt8]) {
        guard !value.isEmpty else { return }
        varint(UInt64(field << 3 | 2))
        varint(UInt64(value.count))
        bytes += value
    }

    private mutating func varint(_ value: UInt64) {
        var value = value
        while value > 0x7F {
            bytes.append(UInt8(value & 0x7F) | 0x80)
            value >>= 7
        }
        bytes.append(UInt8(value))
    }
}

enum ProtobufReader {
    enum Value: Equatable { case varint(UInt64), bytes([UInt8]) }
    struct Malformed: Error {}

    static func fields(_ bytes: [UInt8]) throws -> [(number: Int, value: Value)] {
        var fields: [(Int, Value)] = []
        var i = 0
        func varint() throws -> UInt64 {
            var value: UInt64 = 0
            var shift: UInt64 = 0
            while i < bytes.count, shift < 64 {
                let byte = bytes[i]
                i += 1
                value |= UInt64(byte & 0x7F) << shift
                if byte < 0x80 { return value }
                shift += 7
            }
            throw Malformed()
        }
        while i < bytes.count {
            let key = try varint()
            let number = Int(key >> 3)
            switch key & 7 {
            case 0: fields.append((number, .varint(try varint())))
            case 1: i += 8
            case 5: i += 4
            case 2:
                let length = try varint()
                guard length <= UInt64(bytes.count - i) else { throw Malformed() }
                fields.append((number, .bytes(Array(bytes[i..<i + Int(length)]))))
                i += Int(length)
            default: throw Malformed()
            }
        }
        return fields
    }
}
