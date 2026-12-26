import Foundation

/// A command-line program that changes the pitch of a WAV file and keeps its length, like Rubber Band or SoX, and can change
/// its speed without its pitch.
/// It works on whole files, so what is heard or spotted is rendered first, see `PitchedFiles`.
struct PitchProgram: Codable, Hashable, Sendable {
    /// Its full path.
    var executable = ""
    /// Split like a shell would, quotes included. The placeholders are replaced in each one, see `arguments(input:output:change:)`.
    var arguments = ""

    var name: String { URL(filePath: executable).lastPathComponent }
    var exists: Bool { FileManager.default.isExecutableFile(atPath: executable) }
    /// Those it can be given, none when it isn't a known program.
    var presets: [PitchProgramPreset] { PitchProgramPreset.presets(for: name) }
    /// The one whose arguments it has. Setting nil does nothing.
    var preset: PitchProgramPreset? {
        get { presets.first { $0.arguments == arguments } }
        set { if let newValue { arguments = newValue.arguments } }
    }
    /// It's given the speed change (`{speed}`): it can change the speed without the pitch.
    var followsSpeed: Bool { arguments.contains("{speed}") }

    /// Another program gets arguments of its own: those of its first preset. The same one elsewhere, or another version of it, keeps them.
    mutating func choose(_ path: String) {
        let presets = presets, oldName = name
        executable = path
        if self.presets != presets || presets.isEmpty && name != oldName { arguments = "" }
        arguments = PitchProgramPreset.arguments(arguments, for: name)
    }

    /// `{input}` and `{output}` are WAV files, `{semitones}`, `{cents}` and `{ratio}` the pitch slider's change of pitch,
    /// `{speed}` how much faster it plays, without its pitch (2 is twice as fast, half as long).
    func arguments(input: URL, output: URL, change: PitchChange) -> [String] {
        let values = [
            "{input}": input.path(percentEncoded: false),
            "{output}": output.path(percentEncoded: false),
            "{semitones}": Self.text(change.semitones),
            "{cents}": Self.text((change.semitones * 100).rounded()),
            "{ratio}": Self.text(pow(2, change.semitones / 12)),
            "{speed}": Self.text(change.speed),
        ]
        return Self.split(arguments).map { word in
            values.reduce(word) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
        }
    }

    /// Writes `output` from `input`. Stopped when the task is cancelled.
    @concurrent func run(input: URL, output: URL, change: PitchChange) async throws {
        guard exists else { throw PitchProgramError.notFound(executable.isEmpty ? "" : name) }
        let process = Process()
        process.executableURL = URL(filePath: executable)
        process.arguments = arguments(input: input, output: output, change: change)
        process.currentDirectoryURL = output.deletingLastPathComponent()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        // In a file: a pipe that nobody reads would block a talkative program.
        let log = output.deletingLastPathComponent().appending(path: "\(output.lastPathComponent).log")
        FileManager.default.createFile(atPath: log.path(percentEncoded: false), contents: nil)
        let logHandle = try FileHandle(forWritingTo: log)
        defer { try? logHandle.close() }
        process.standardError = logHandle

        let launcher = ProcessLauncher()
        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
                do { try launcher.launch(process) } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            launcher.cancel()
        }
        try Task.checkCancellation()
        guard status == 0 else {
            let message = (try? String(contentsOf: log, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw PitchProgramError.failed(name, status, message.split(separator: "\n").last.map(String.init) ?? "")
        }
        guard FileManager.default.fileExists(atPath: output.path(percentEncoded: false)) else { throw PitchProgramError.noOutput(name) }
    }

    /// Without a useless ".0", and with a point whatever the language.
    private static func text(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
    }

    /// Words separated by spaces, except in quotes. A backslash keeps the next character as it is.
    static func split(_ line: String) -> [String] {
        var words: [String] = [], word = "", quote: Character?, inWord = false, escaped = false
        for character in line {
            if escaped {
                word.append(character)
                escaped = false
            } else if character == "\\", quote != "'" {
                escaped = true
                inWord = true
            } else if let open = quote {
                if character == open { quote = nil } else { word.append(character) }
            } else if character == "\"" || character == "'" {
                quote = character
                inWord = true
            } else if character.isWhitespace {
                if inWord { words.append(word) }
                word = ""
                inWord = false
            } else {
                word.append(character)
                inWord = true
            }
        }
        if inWord { words.append(word) }
        return words
    }
}
