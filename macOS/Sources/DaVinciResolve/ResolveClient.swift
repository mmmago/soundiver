import AppKit

/// Talks to DaVinci Resolve Studio through its scripting API: `ResolveScript`, run once per request by the Python that comes with Resolve.
struct ResolveClient: Sendable {
    /// Also that of the free edition, and the start of those of the App Store.
    static let bundleIdentifierPrefix = "com.blackmagic-design.DaVinciResolve"

    /// The tests have their own, with a stand-in for Resolve's module, to never reach the project that is open.
    let python: URL
    var environment: [String: String]?

    private struct Answer<Result: Decodable>: Decodable {
        let ok: Bool
        let result: Result?
        let error: String?
        let code: String?
    }

    /// That of the Resolve that is open: several can be installed.
    static func running() throws -> ResolveClient {
        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier?.hasPrefix(bundleIdentifierPrefix) == true }),
              let bundle = app.bundleURL else { throw ResolveError.notRunning }
        let python = bundle.appending(path: "Contents/Applications/ResolvePython")
        guard FileManager.default.isExecutableFile(atPath: python.path(percentEncoded: false)) else { throw ResolveError.outdated }
        return ResolveClient(python: python)
    }

    @concurrent func send<Response: Decodable & Sendable>(_ command: String, _ body: [String: any Sendable] = [:], timeout: Duration = .seconds(15)) async throws -> Response {
        var request: [String: Any] = body
        request["command"] = command
        let data = try JSONSerialization.data(withJSONObject: request)
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = python
        process.arguments = ["-c", ResolveScript.source]
        if let environment { process.environment = environment }
        // Python looks for modules in the folder it's started from.
        process.currentDirectoryURL = URL(filePath: "/")
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let launcher = ProcessLauncher()
        // A window of Resolve that asks something keeps it from answering.
        let limit = Task {
            try await Task.sleep(for: timeout)
            launcher.cancel()
        }
        defer { limit.cancel() }
        let written = try await withTaskCancellationHandler {
            try launcher.launch(process)
            try? input.fileHandleForWriting.write(contentsOf: data)
            try? input.fileHandleForWriting.close()
            let written = try output.fileHandleForReading.readToEnd() ?? Data()
            process.waitUntilExit()
            return written
        } onCancel: { launcher.cancel() }
        try Task.checkCancellation()
        guard let line = written.split(separator: 0x0A).last, let answer = try? JSONDecoder().decode(Answer<Response>.self, from: Data(line)) else {
            throw ResolveError.refused("no answer. Does one of its windows ask something?")
        }
        if answer.ok, let result = answer.result { return result }
        switch answer.code {
        case "noScripting": throw ResolveError.noScripting
        case "noProject": throw ResolveError.noProject
        case "noTimeline": throw ResolveError.noTimeline
        default: throw ResolveError.refused(answer.error ?? "unknown error")
        }
    }
}
