import Foundation

/// Runs the `PluginScanner` tool of the app, which loads plugins in a process of its own: one that crashes or hangs only takes the scanner with it.
enum ScannerProcess {
    /// The JSON object it wrote. nil when it fails, crashes or takes more than `timeout`.
    static func run(_ arguments: [String], timeout: Duration = .seconds(30)) async -> [String: Any]? {
        guard let scanner = Bundle.soundiver.url(forAuxiliaryExecutable: "PluginScanner") else { return nil }
        let data: Data? = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = scanner
                process.arguments = arguments
                let output = Pipe()
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                do { try process.run() } catch {
                    continuation.resume(returning: nil)
                    return
                }
                let pid = process.processIdentifier
                let deadline = DispatchWorkItem { kill(pid, SIGKILL) }
                DispatchQueue.global().asyncAfter(deadline: .now() + Double(timeout.components.seconds), execute: deadline)
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                deadline.cancel()
                continuation.resume(returning: process.terminationReason == .exit && process.terminationStatus == 0 ? data : nil)
            }
        }
        return data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
}
