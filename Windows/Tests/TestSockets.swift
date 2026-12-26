import WinSDK

typealias sockaddr = WinSDK.sockaddr
typealias sockaddr_in = WinSDK.sockaddr_in
typealias sa_family_t = UInt16
typealias in_port_t = UInt16
typealias socklen_t = Int32
let AF_INET = WinSDK.AF_INET, SOCK_STREAM = WinSDK.SOCK_STREAM
func inet_addr(_ address: String) -> UInt32 { WinSDK.inet_addr(address) }

/// The few of the Mac's calls that the stand-ins for DAWs use, on Windows' sockets.
enum TestSockets {
    private static let isStarted: Bool = { var data = WSADATA(); return WSAStartup(0x0202, &data) == 0 }()

    static func socket(_ family: Int32, _ kind: Int32, _ proto: Int32) -> Int32 {
        guard isStarted else { return -1 }
        let made = WinSDK.socket(family, kind, proto)
        return made == INVALID_SOCKET ? -1 : Int32(made)
    }
    static func bind(_ socket: Int32, _ address: UnsafePointer<sockaddr>, _ length: socklen_t) -> Int32 { WinSDK.bind(SOCKET(socket), address, length) }
    static func listen(_ socket: Int32, _ count: Int32) -> Int32 { WinSDK.listen(SOCKET(socket), count) }
    static func getsockname(_ socket: Int32, _ address: UnsafeMutablePointer<sockaddr>, _ length: UnsafeMutablePointer<socklen_t>) -> Int32 { WinSDK.getsockname(SOCKET(socket), address, length) }
    static func accept(_ socket: Int32, _: UnsafeMutablePointer<sockaddr>?, _: UnsafeMutablePointer<socklen_t>?) -> Int32 {
        let client = WinSDK.accept(SOCKET(socket), nil, nil)
        return client == INVALID_SOCKET ? -1 : Int32(client)
    }
    static func connect(_ socket: Int32, _ address: UnsafePointer<sockaddr>, _ length: socklen_t) -> Int32 { WinSDK.connect(SOCKET(socket), address, length) }
    static func read(_ socket: Int32, _ bytes: UnsafeMutableRawPointer, _ count: Int) -> Int { Int(recv(SOCKET(socket), bytes.assumingMemoryBound(to: CChar.self), Int32(count), 0)) }
    static func write(_ socket: Int32, _ bytes: UnsafeRawPointer, _ count: Int) -> Int { Int(send(SOCKET(socket), bytes.assumingMemoryBound(to: CChar.self), Int32(count), 0)) }
    static func close(_ socket: Int32) { closesocket(SOCKET(socket)) }
}
