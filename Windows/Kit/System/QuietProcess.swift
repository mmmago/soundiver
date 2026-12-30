import Foundation
import Synchronization
import WinSDK

/// Foundation's `Process`, as far as Soundiver uses it for the programs of others, without a console: Foundation's opens one over the app for each command it starts.
public final class QuietProcess: Sendable {
    private struct State: @unchecked Sendable {
        var executableURL: URL?, arguments: [String] = [], currentDirectoryURL: URL?
        var streams: [FileHandle?] = [nil, nil, nil]
        var terminationHandler: (@Sendable (QuietProcess) -> Void)?
        /// Kept until this is let go of, so that its number isn't given to another one.
        var process: HANDLE?, status: Int32 = 0, isRunning = false
    }
    private let state = Mutex(State())

    public init() {}
    deinit { state.withLock { if let process = $0.process { CloseHandle(process) } } }

    private func read<Value: Sendable>(_ value: @Sendable (State) -> Value) -> Value { state.withLock { value($0) } }
    public var executableURL: URL? { get { read { $0.executableURL } } set { state.withLock { $0.executableURL = newValue } } }
    public var arguments: [String]? { get { read { $0.arguments } } set { state.withLock { $0.arguments = newValue ?? [] } } }
    public var currentDirectoryURL: URL? { get { read { $0.currentDirectoryURL } } set { state.withLock { $0.currentDirectoryURL = newValue } } }
    public var standardInput: FileHandle? { get { read { $0.streams[0] } } set { state.withLock { $0.streams[0] = newValue } } }
    public var standardOutput: FileHandle? { get { read { $0.streams[1] } } set { state.withLock { $0.streams[1] = newValue } } }
    public var standardError: FileHandle? { get { read { $0.streams[2] } } set { state.withLock { $0.streams[2] = newValue } } }
    public var terminationHandler: (@Sendable (QuietProcess) -> Void)? { get { read { $0.terminationHandler } } set { state.withLock { $0.terminationHandler = newValue } } }
    public var isRunning: Bool { read { $0.isRunning } }
    public var terminationStatus: Int32 { read { $0.status } }

    /// A word as the program will read it back: in quotes when it has to be, with the backslashes before a quote doubled.
    static func quoted(_ word: String) -> String {
        guard word.isEmpty || word.contains(where: { " \t\n\"".contains($0) }) else { return word }
        var text = "\"", backslashes = 0
        for character in word {
            if character == "\\" { backslashes += 1; continue }
            text += String(repeating: "\\", count: character == "\"" ? 2 * backslashes + 1 : backslashes) + String(character)
            backslashes = 0
        }
        return text + String(repeating: "\\", count: 2 * backslashes) + "\""
    }

    public func run() throws {
        let process: UInt = try state.withLock { state in
            guard let program = state.executableURL?.filePath.replacingOccurrences(of: "/", with: "\\") else { throw CocoaError(.fileNoSuchFile) }
            var line = Array(([program] + state.arguments).map(Self.quoted).joined(separator: " ").utf16) + [0]
            let folder = state.currentDirectoryURL.map { Array($0.filePath.utf16) + [0] }
            // The program gets a copy of each stream, and nothing else that is open here.
            var streams: [HANDLE?] = [nil, nil, nil]
            defer { streams.forEach { if let handle = $0 { CloseHandle(handle) } } }
            for (index, stream) in state.streams.enumerated() {
                if let stream, stream !== FileHandle.nullDevice {
                    guard DuplicateHandle(GetCurrentProcess(), stream._handle, GetCurrentProcess(), &streams[index], 0, true, DWORD(DUPLICATE_SAME_ACCESS)) else { throw Self.problem(program) }
                } else {
                    var shares = SECURITY_ATTRIBUTES(nLength: DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size), lpSecurityDescriptor: nil, bInheritHandle: true)
                    let handle = "NUL".withCString(encodedAs: UTF16.self) { CreateFileW($0, GENERIC_READ | DWORD(GENERIC_WRITE), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), &shares, DWORD(OPEN_EXISTING), 0, nil) }
                    streams[index] = handle == INVALID_HANDLE_VALUE ? nil : handle
                }
            }
            var size: SIZE_T = 0
            InitializeProcThreadAttributeList(nil, 1, 0, &size)
            let list = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16), attributes = OpaquePointer(list)
            defer { list.deallocate() }
            guard InitializeProcThreadAttributeList(attributes, 1, 0, &size) else { throw Self.problem(program) }
            defer { DeleteProcThreadAttributeList(attributes) }
            var given = streams.compactMap { $0 }, information = PROCESS_INFORMATION()
            let started = given.withUnsafeMutableBufferPointer { given in
                // PROC_THREAD_ATTRIBUTE_HANDLE_LIST
                guard UpdateProcThreadAttribute(attributes, 0, 0x20002, given.baseAddress, SIZE_T(given.count * MemoryLayout<HANDLE>.stride), nil, nil) else { return false }
                var startup = STARTUPINFOEXW()
                startup.StartupInfo.cb = DWORD(MemoryLayout<STARTUPINFOEXW>.size)
                startup.StartupInfo.dwFlags = DWORD(STARTF_USESTDHANDLES)
                (startup.StartupInfo.hStdInput, startup.StartupInfo.hStdOutput, startup.StartupInfo.hStdError) = (streams[0], streams[1], streams[2])
                startup.lpAttributeList = attributes
                return withUnsafeMutablePointer(to: &startup) { startup in
                    startup.withMemoryRebound(to: STARTUPINFOW.self, capacity: 1) { startup in
                        CreateProcessW(nil, &line, nil, nil, true, DWORD(CREATE_NO_WINDOW | EXTENDED_STARTUPINFO_PRESENT), nil, folder, startup, &information)
                    }
                }
            }
            guard started, let process = information.hProcess else { throw Self.problem(program) }
            CloseHandle(information.hThread)
            state.process = process
            state.isRunning = true
            return UInt(bitPattern: process)
        }
        let thread = Thread { [self] in
            let process = HANDLE(bitPattern: process)
            WaitForSingleObject(process, INFINITE)
            var status: DWORD = 0
            GetExitCodeProcess(process, &status)
            let handler = state.withLock { state in
                state.status = Int32(bitPattern: status)
                state.isRunning = false
                defer { state.terminationHandler = nil }
                return state.terminationHandler
            }
            handler?(self)
        }
        thread.start()
    }
    /// Once it has ended.
    public func waitUntilExit() {
        guard let process = state.withLock({ $0.process.map { UInt(bitPattern: $0) } }) else { return }
        WaitForSingleObject(HANDLE(bitPattern: process), INFINITE)
    }
    private static func problem(_ program: String) -> any Error {
        let code = GetLastError()
        return CocoaError(code == DWORD(ERROR_FILE_NOT_FOUND) || code == DWORD(ERROR_PATH_NOT_FOUND) ? .fileNoSuchFile : code == DWORD(ERROR_ACCESS_DENIED) ? .fileReadNoPermission : .executableNotLoadable, userInfo: [NSFilePathErrorKey: program])
    }

    public func terminate() { state.withLock { if $0.isRunning, let process = $0.process { TerminateProcess(process, 15) } } }
}
