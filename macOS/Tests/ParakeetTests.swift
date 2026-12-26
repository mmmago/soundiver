import AppKit
import AVFoundation
import SwiftUI
import Synchronization
import Testing
@testable import Soundiver

/// Those that need Parakeet itself run where it's installed, or with TEST_RUNNER_PARAKEET_MODEL=<the folder of its files>.
@Suite struct ParakeetTests {
    // MARK: The choice

    @Test func parakeetComesBeforeTheLanguageOfAFile() {
        #expect(TranscriptionEngine(language: "mul") == .parakeet && TranscriptionEngine(language: "fr_BE") == .macOS)
        #expect(TranscriptionEngine.language(own: "nl_BE", default: "fr_BE") == "nl_BE")
        #expect(TranscriptionEngine.language(own: nil, default: "fr_BE") == "fr_BE")
        #expect(TranscriptionEngine.language(own: "nl_BE", default: "mul") == "mul")
        #expect(TranscriptionLanguages.name(of: "mul") == "Parakeet")
        #expect(TranscriptionError.notDownloaded(Locale(identifier: "mul")).localizedDescription == "Parakeet isn't downloaded.")
    }

    /// Changing the engine asks for the words again, and goes back to macOS's with its language.
    @MainActor @Test func choosesWhatTranscribes() async throws {
        let scratch = try Scratch()
        let url = try scratch.tone("a.wav", frequencies: [440, 440])
        let store = try LibraryStore(location: scratch.url.appending(path: "Library.sqlite"))
        let model = try AppModel(store: store)
        let saved = UserDefaults.standard.object(forKey: "transcriptionEngine"), engine = model.transcriptionEngine
        defer {
            model.transcriptionEngine = engine
            UserDefaults.standard.set(saved, forKey: "transcriptionEngine")
        }
        model.transcriptionEngine = .parakeet
        #expect(model.defaultTranscriptLanguage == "mul")
        // Before macOS 26, it was already that one: nothing is saved.
        if engine == .macOS { #expect(UserDefaults.standard.string(forKey: "transcriptionEngine") == "parakeet") }
        _ = try store.addDatabase(name: "Test", root: scratch.url.path)
        try await Indexer.scan(store.databases()[0], in: store) { _, _ in }
        let id = try #require(try await store.search("", in: .all, sort: .name, ascending: true).first)
        // One chosen for macOS's recognizer.
        try store.setTranscriptLanguage("nl_BE", of: id)
        #expect(try await words(of: url, id: id, in: store, language: model.defaultTranscriptLanguage) == ["mul"])
        if TranscriptionEngine.available.contains(.macOS) {
            model.transcriptionEngine = .macOS
            #expect(model.defaultTranscriptLanguage == model.transcriptionLanguage)
            #expect(try await words(of: url, id: id, in: store, language: "fr_BE") == ["nl_BE"])
        }
    }

    /// The languages that a database is transcribed in, with a stand-in for the recognizer.
    @MainActor private func words(of url: URL, id: Int64, in store: LibraryStore, language: String) async throws -> [String] {
        let asked = Mutex<[String]>([])
        let transcription = DatabaseTranscription(store: store) { _, language, _ in
            asked.withLock { $0.append(language) }
            return [0: [TranscriptWord(text: "ok", start: 0, end: 0.5)]]
        }
        try store.removeTranscripts(of: id)
        transcription.start(try store.databases()[0], language: language)
        for _ in 0..<100 where !transcription.progress.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        // What is kept is found again under that language.
        let kept = asked.withLock { $0 }
        for language in kept {
            #expect(try store.transcript(for: TranscriptRequest(source: TranscriptSource(url: url, channel: 0, fileID: id), language: language))?.words.count == 1)
        }
        return kept
    }

    // MARK: Voices and words

    /// An English voice, unless told otherwise: the Mac's own may be of another language.
    private func say(_ text: String, voice: String = "Samantha", to url: URL, rate: Int = 48000) throws {
        let say = Process()
        say.executableURL = URL(filePath: "/usr/bin/say")
        say.arguments = ["-v", voice, "-o", url.path(percentEncoded: false), "--file-format=WAVE", "--data-format=LEF32@\(rate)", text]
        try say.run()
        say.waitUntilExit()
    }

    private func samples(_ url: URL) throws -> (samples: [Float], rate: Double) {
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        return (Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength))), file.processingFormat.sampleRate)
    }

    /// The libraries are opened, and each passage is found where it is, whatever the rate.
    @Test(arguments: [16000, 48000, 96000]) func findsTheVoices(rate: Int) throws {
        let scratch = try Scratch()
        let url = scratch.url.appending(path: "speech.wav")
        try say("[[slnc 2000]] Where were you last night? [[slnc 3000]] Nobody came to the station.", to: url, rate: rate)
        let (voice, rate) = try samples(url)
        var found: [Range<Double>] = []
        let detector = try VoiceDetector(sampleRate: rate) { _, count, start in found.append(start..<start + Double(count) / 16000) }
        for start in stride(from: 0, to: voice.count, by: 32768) {
            try voice[start..<min(voice.count, start + 32768)].withUnsafeBufferPointer { try detector.listen($0.baseAddress!, count: $0.count) }
        }
        try detector.finish()
        try #require(found.count == 2, "\(found)")
        #expect((1.5...2.3).contains(found[0].lowerBound) && found[1].lowerBound - found[0].upperBound > 2, "\(found)")
    }

    private func words(_ url: URL, channel: Int = 0, passage: Range<Double>? = nil) async throws -> [TranscriptWord] {
        var words: [TranscriptWord] = []
        for try await update in Transcriber.transcribe(url, channel: channel, language: TranscriptionEngine.parakeetLanguage, passage: passage) {
            if case .words(let found) = update { words += found }
        }
        return words
    }

    @Test(.enabled(if: !ParakeetModel.isInstalled)) func asksForParakeet() async throws {
        let scratch = try Scratch()
        let url = try scratch.tone("a.wav", frequencies: [440])
        await #expect(throws: TranscriptionError.notDownloaded(Locale(identifier: "mul"))) { try await words(url) }
    }

    /// Speech on the second channel only, the first a tone: its words, where they are.
    @Test(.enabled(if: ParakeetModel.isInstalled)) func parakeetTranscribesOneChannel() async throws {
        let scratch = try Scratch()
        let speech = scratch.url.appending(path: "speech.wav"), url = scratch.url.appending(path: "rush.wav")
        try say("Scene twelve, take three. [[slnc 2000]] Where were you last night?", to: speech)
        let (voice, rate) = try samples(speech)
        let writer = try WAVWriter(url: url, sampleRate: Int(rate), channels: 2, encoding: .int24, description: "")
        let buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: rate, channels: 2), frameCapacity: AVAudioFrameCount(voice.count))!
        buffer.frameLength = buffer.frameCapacity
        for i in voice.indices {
            buffer.floatChannelData![0][i] = 0.1 * Float(sin(2 * .pi * 1000 * Double(i) / rate))
            buffer.floatChannelData![1][i] = voice[i]
        }
        try writer.write(buffer)
        try writer.close()
        let found = try await words(url, channel: 1)
        let text = found.map(\.text).joined(separator: " ").lowercased()
        #expect(text.contains("take three") && text.contains("last night"), "\(text)")
        #expect(zip(found, found.dropFirst()).allSatisfy { $0.start <= $1.start } && found.allSatisfy { $0.start <= $0.end && $0.end <= Double(voice.count) / rate + 0.1 })
        let three = try #require(found.firstIndex { $0.text.lowercased().hasPrefix("three") }, "\(found)")
        try #require(three + 1 < found.count)
        #expect(found[three + 1].start - found[three].end > 1.5, "\(found)")
        #expect(try await words(url, channel: 0).isEmpty)
        // Only a part: the times are still those of the file.
        let part = try await words(url, channel: 1, passage: found[three + 1].start - 0.5..<Double(voice.count) / rate)
        #expect(part.map(\.text) == found[(three + 1)...].map(\.text) && abs(part[0].start - found[three + 1].start) < 0.1, "\(part)")
        await #expect(throws: TranscriptionError.noChannel(2)) { try await words(url, channel: 2) }
    }

    /// Without being told which language it is.
    @Test(.enabled(if: ParakeetModel.isInstalled), arguments: [("Thomas", "Où étais-tu hier soir ? Personne n'est venu à la gare.", "hier soir"),
                                                               ("Ellen", "Waar was je gisteravond? Niemand kwam naar het station.", "gisteravond")])
    func parakeetFindsTheLanguage(voice: String, text: String, expected: String) async throws {
        let scratch = try Scratch()
        let url = scratch.url.appending(path: "speech.wav")
        try say(text, voice: voice, to: url)
        // The voice isn't on this Mac: nothing to check.
        guard let length = try? AVAudioFile(forReading: url).length, length > 0 else { return }
        let found = try await words(url).map(\.text).joined(separator: " ").lowercased()
        #expect(found.contains(expected), "\(found)")
    }

    /// Several files at once, as a database does, then stopped.
    @Test(.enabled(if: ParakeetModel.isInstalled)) func parakeetTranscribesSeveralAtOnce() async throws {
        let scratch = try Scratch()
        let url = scratch.url.appending(path: "speech.wav")
        try say("Where were you last night?", to: url)
        let pending = PendingTranscription(id: 1, path: url.path, channels: 1, language: nil, size: 0, modified: 0, tracks: .all, weight: 1)
        let texts = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<4 {
                group.addTask { try await DatabaseTranscription.words(of: pending, language: "mul") { _ in }[0, default: []].map(\.text).joined(separator: " ") }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        #expect(texts.count == 4 && Set(texts).count == 1 && texts[0].lowercased().contains("last night"), "\(texts)")
        let stopped = Task { try await DatabaseTranscription.words(of: pending, language: "mul") { _ in } }
        stopped.cancel()
        await #expect(throws: CancellationError.self) { try await stopped.value }
    }

    // MARK: Pictures

    /// TEST_RUNNER_PARAKEET_PICTURE=<file.png>: the settings with Parakeet, then with macOS (".macOS.png").
    @MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PARAKEET_PICTURE"] != nil)) func drawsTheSettings() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["PARAKEET_PICTURE"])
        let scratch = try Scratch()
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        let saved = UserDefaults.standard.object(forKey: "transcriptionEngine"), engine = model.transcriptionEngine
        defer {
            model.transcriptionEngine = engine
            UserDefaults.standard.set(saved, forKey: "transcriptionEngine")
        }
        for (engine, file) in [(TranscriptionEngine.parakeet, path), (.macOS, path + ".macOS.png")] {
            model.transcriptionEngine = engine
            let view = NSHostingView(rootView: TranscriptionSettingsView(model: model).buttonStyle(BarButtonStyle()).frame(width: 760, height: 760))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 760), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }
            try await Task.sleep(for: .seconds(1))
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try #require(bitmap.representation(using: .png, properties: [:])).write(to: URL(filePath: file))
        }
    }
}
