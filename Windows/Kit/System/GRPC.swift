import Foundation

// What the app uses of gRPC Swift, over `HTTP2Connection`: calls with one message each way, to a program of this computer.

public protocol GRPCContiguousBytes {
    init<Bytes: Sequence>(_ bytes: Bytes) where Bytes.Element == UInt8
    func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R
}
extension [UInt8]: GRPCContiguousBytes {}

public protocol MessageSerializer<Message>: Sendable { associatedtype Message; func serialize<Bytes: GRPCContiguousBytes>(_ message: Message) throws -> Bytes }
public protocol MessageDeserializer<Message>: Sendable { associatedtype Message; func deserialize<Bytes: GRPCContiguousBytes>(_ bytes: Bytes) throws -> Message }

public struct RPCError: Error, Sendable {
    public struct Code: Hashable, Sendable { let rawValue: Int; public static let unavailable = Self(rawValue: 14), deadlineExceeded = Self(rawValue: 4), unknown = Self(rawValue: 2) }
    public let code: Code
    public let message: String
}

public struct CallOptions: Sendable { public static let defaults = CallOptions(); public var waitForReady: Bool? = nil, timeout: Duration? = nil }
public struct MethodDescriptor: Sendable { let path: String; public init(fullyQualifiedService service: String, method: String) { path = "/\(service)/\(method)" } }
public struct ClientRequest<Message>: @unchecked Sendable { public let message: Message; public init(message: Message) { self.message = message } }
public struct ClientResponse<Message>: @unchecked Sendable { public let message: Message }

public enum HTTP2ClientTransport {
    public struct Posix: Sendable {
        public enum Target: Sendable { case ipv4(address: String, port: Int) }
        public enum Security: Sendable { case plaintext }
        let port: Int
        public init(target: Target, transportSecurity: Security) throws { switch target { case .ipv4(_, let port): self.port = port } }
    }
}

public final class GRPCClient<Transport>: @unchecked Sendable {
    /// The connection is used there, one call after the other.
    private let queue = DispatchQueue(label: "Soundiver.gRPC", qos: .userInitiated)
    private let port: Int
    private var connection: HTTP2Connection?
    init(port: Int) { self.port = port }

    public func unary<Input: Sendable, Output: Sendable, S: MessageSerializer, D: MessageDeserializer, R>(
        request: ClientRequest<Input>, descriptor: MethodDescriptor, serializer: S, deserializer: D, options: CallOptions,
        onResponse: (ClientResponse<Output>) async throws -> R) async throws -> R where S.Message == Input, D.Message == Output {
        let message: [UInt8] = try serializer.serialize(request.message)
        let count = message.count
        // Not compressed, then its length.
        let body = [0] + (0..<4).map { UInt8(truncatingIfNeeded: count >> ((3 - $0) * 8)) } + message
        let seconds = options.timeout.map { Double($0.components.seconds) + Double($0.components.attoseconds) / 1e18 } ?? 60
        let answer: [UInt8] = try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in continuation.resume(with: Result { try exchange(descriptor.path, body, seconds) }) }
        }
        return try await onResponse(ClientResponse(message: try deserializer.deserialize(answer)))
    }

    private func exchange(_ path: String, _ body: [UInt8], _ seconds: Double) throws -> [UInt8] {
        do {
            if connection == nil { connection = try HTTP2Connection(port: port) }
            let answer = try connection!.post(path, body, timeout: seconds)
            let status = answer.headers["grpc-status"].flatMap { Int($0) } ?? (answer.headers[":status"] == "200" ? 0 : 2)
            guard status == 0 else { throw RPCError(code: .init(rawValue: status), message: answer.headers["grpc-message"]?.removingPercentEncoding ?? "error \(status)") }
            guard answer.body.count >= 5 else { throw RPCError(code: .unknown, message: "an empty answer") }
            return Array(answer.body.dropFirst(5))
        } catch let failure as HTTP2Connection.Failure {
            connection = nil
            switch failure {
            case .notListening, .lost: throw RPCError(code: .unavailable, message: "the connection was lost")
            case .noAnswer: throw RPCError(code: .deadlineExceeded, message: "no answer")
            case .refused(let code): throw RPCError(code: .unknown, message: "the call was refused (\(code))")
            }
        }
    }
}

public func withGRPCClient<R: Sendable>(transport: HTTP2ClientTransport.Posix, _ body: (GRPCClient<HTTP2ClientTransport.Posix>) async throws -> R) async throws -> R {
    try await body(GRPCClient(port: transport.port))
}
