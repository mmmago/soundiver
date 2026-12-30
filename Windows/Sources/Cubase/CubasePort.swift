import Foundation
import SDPlatform
import SoundiverKit

/// The other end of the MIDI port that Cubase's script (`CubaseRemoteScript`) looks for. An app can't make one on Windows: the port is a driver of our
/// own (`CubasePort/port.cpp`), that an administrator lets in once. It's only seen in Cubase, and gives what passes there to a named pipe.
final class CubasePort: @unchecked Sendable {
    /// What the script looks for.
    static let name = "Soundiver Spot"
    /// The tests' has another name, never to reach the project open in Cubase.
    static let shared = CubasePort(name: UserDefaults.standard.string(forKey: "cubasePort") ?? name)

    /// Whether Windows has the port, in this version of it.
    static var isInstalled: Bool { sd_cubase_port_is_there() }

    private let name: String
    private let lock = NSLock()
    private var pipe: OpaquePointer?
    private var opened: ContinuousClock.Instant?

    private(set) lazy var link = CubaseLink { [weak self] in self?.send($0) }

    init(name: String) { self.name = name }

    deinit { if let pipe { sd_pipe_close(pipe) } }

    /// Returns since when it's there.
    @discardableResult
    func open() throws -> ContinuousClock.Instant {
        try lock.withLock {
            if let opened { return opened }
            guard Self.isInstalled || name != Self.name else { throw CubaseError.noPort }
            // It's closed before this is let go of.
            let user = Unmanaged.passUnretained(link).toOpaque()
            pipe = name.withWide { sd_pipe_open($0, user) { user, bytes, count in
                guard let user, let bytes else { return }
                Unmanaged<CubaseLink>.fromOpaque(user).takeUnretainedValue().receive(Data(bytes: bytes, count: Int(count)))
            } }
            let now = ContinuousClock.now
            opened = now
            return now
        }
    }

    private func send(_ json: Data) {
        guard let pipe = lock.withLock({ pipe }) else { return }
        let bytes = Array(json)
        _ = sd_pipe_send(pipe, bytes, Int32(bytes.count))
    }

    /// Adds the port to Windows, or takes it out of it, once the user has let it. Returns false when they didn't.
    @concurrent static func install(removes: Bool = false) async throws -> Bool {
        let program = Bundle.main.bundleURL.appending(path: "Extensions/Soundiver MIDI Port.exe").shownPath
        let answer = program.withWide { program in (removes ? "/remove" : "").withWide { sd_run_as_administrator(program, $0) } }
        switch answer {
        case 0: return true
        case -1: return false
        case 2: throw CubaseError.refused("Windows has no room for one more MIDI driver")
        default: throw CubaseError.refused("the MIDI port couldn't be \(removes ? "removed" : "added")")
        }
    }
}
