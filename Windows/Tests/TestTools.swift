import Foundation
import SQLite3
import SoundiverKit
import WinSDK
@testable import Soundiver

/// What the Mac's tests take from the Mac, as Windows' have it: beside the program of the tests.
enum TestTools {
    private static let folder = URL(filePath: CommandLine.arguments[0]).deletingLastPathComponent()
    /// Copies, or does nothing: see TestTool.cpp.
    static let program = folder.appending(path: "TestTool.exe").filePath

    /// In place of Apple's low-pass filter.
    static let lowpass = EffectPlugin(kind: .vst3(path: folder.appending(path: "Lowpass.vst3").filePath, classID: nil), name: "Lowpass", manufacturer: "Soundiver")
    static let cutoff: UInt32 = 0
    /// Of the last one made: its frequency turned as in its window, then what the audio thread has.
    static func turn(_ hertz: Double) { unsafeBitCast(function("LowpassTurn"), to: (@convention(c) (Double) -> Void).self)(hertz) }
    static var frequency: Double { unsafeBitCast(function("LowpassFrequency"), to: (@convention(c) () -> Double).self)() }
    private static func function(_ name: String) -> FARPROC {
        let module = "Lowpass.vst3".withCString(encodedAs: UTF16.self) { GetModuleHandleW($0) }
        guard let found = GetProcAddress(module, name) else { fatalError("The low-pass filter of the tests isn't loaded.") }
        return found
    }

    /// Where Swift's own Python is.
    static let python: URL? = {
        let swift = URL(filePath: ProcessInfo.processInfo.environment["LOCALAPPDATA"] ?? "C:/").appending(path: "Programs/Swift")
        let versions = (try? FileManager.default.contentsOfDirectory(at: swift, includingPropertiesForKeys: nil)) ?? []
        return versions.filter { $0.lastPathComponent.hasPrefix("Python-") }.map { $0.appending(path: "usr/bin") }.first { FileManager.default.fileExists(atPath: $0.appending(path: "python.exe").filePath) }
    }()
    /// It finds the modules that are beside it.
    static func python(in folder: URL) throws -> URL {
        guard let python else { throw CocoaError(.fileNoSuchFile) }
        for file in try FileManager.default.contentsOfDirectory(at: python, includingPropertiesForKeys: nil) { try FileManager.default.copyItem(at: file, to: folder.appending(path: file.lastPathComponent)) }
        return folder.appending(path: "python.exe")
    }

    /// As the sqlite3 command: the first value of each row, one per line.
    static func sqlite(_ sql: String, in location: URL) -> String {
        var handle: OpaquePointer?
        defer { sqlite3_close_v2(handle) }
        guard sqlite3_open_v2(location.filePath, &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { return "can't be opened" }
        var lines: [String] = [], problem: UnsafeMutablePointer<CChar>?
        // Its place: an array given with & is the place of its first item.
        _ = withUnsafeMutablePointer(to: &lines) { sqlite3_exec(handle, sql, { lines, count, values, _ in
            if count > 0, let value = values?[0] { lines!.assumingMemoryBound(to: [String].self).pointee.append(String(cString: value)) }
            return 0
        }, $0, &problem) }
        if let problem { lines.append(String(cString: problem)) }
        return lines.joined(separator: "\n")
    }

    /// As the Mac's say command, with one of Windows' voices of that language: "[[slnc 2000]]" is a silence, in milliseconds. Nothing is written without one.
    static func say(_ text: String, voice: String, to url: URL, rate: Int) throws {
        let language = ["Samantha": "en", "Thomas": "fr", "Ellen": "nl"][voice] ?? "en"
        func quoted(_ text: some StringProtocol) -> String { "'" + text.replacingOccurrences(of: "'", with: "''") + "'" }
        var said = "", rest = text[...]
        while let from = rest.range(of: "[[slnc "), let to = rest[from.upperBound...].range(of: "]]") {
            said += "$b.AppendText(\(quoted(rest[..<from.lowerBound])));$b.AppendBreak([TimeSpan]::FromMilliseconds(\(rest[from.upperBound..<to.lowerBound])));"
            rest = rest[to.upperBound...]
        }
        said += "$b.AppendText(\(quoted(rest)));"
        let script = """
            $ProgressPreference = 'SilentlyContinue'; Add-Type -AssemblyName System.Speech; $s = New-Object System.Speech.Synthesis.SpeechSynthesizer
            $v = $s.GetInstalledVoices() | Where-Object { $_.VoiceInfo.Culture.TwoLetterISOLanguageName -eq '\(language)' } | Select-Object -First 1
            if (!$v) { exit }
            $s.SelectVoice($v.VoiceInfo.Name); $b = New-Object System.Speech.Synthesis.PromptBuilder $v.VoiceInfo.Culture; \(said)
            $f = New-Object System.Speech.AudioFormat.SpeechAudioFormatInfo \(rate), Sixteen, Mono
            $s.SetOutputToWaveFile(\(quoted(url.filePath)), $f); $s.Speak($b); $s.Dispose()
            """
        // UTF-16, in Base64: neither the quotes nor the accents go through a command line.
        let bytes = script.utf16.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)] }
        let shell = Process()
        shell.executableURL = URL(filePath: "C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe")
        shell.arguments = ["-NoProfile", "-NonInteractive", "-EncodedCommand", Data(bytes).base64EncodedString()]
        try shell.run()
        shell.waitUntilExit()
    }
}
