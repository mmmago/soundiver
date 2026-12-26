import AVFoundation

/// Sounds pitched by a `PitchProgram`, kept for a while: a sound heard again, or heard then spotted, isn't rendered again.
/// The result has the rate and the channels of the source, and its length, unless the speed changes.
actor PitchedFiles {
    static let shared = PitchedFiles()

    private struct Key: Hashable {
        let url: URL
        let frames: Range<Int>?
        let change: PitchChange
        let program: PitchProgram
    }
    private struct Entry {
        let key: Key
        let folder: URL
        let task: Task<URL, any Error>
        /// One token per call still waiting for it.
        var waiting: Set<UUID> = []
    }
    private var entries: [Entry] = []
    private static let kept = 6
    private let folder = AppIdentity.temporaryFolder.appending(path: "Pitched", directoryHint: .isDirectory)

    init() {
        // What the last launch left.
        try? FileManager.default.removeItem(at: folder)
    }

    /// A WAV with `frames` of the file (nil for all of it), pitched. Stopped when nobody waits for it anymore.
    func file(for url: URL, frames: Range<Int>?, change: PitchChange, program: PitchProgram) async throws -> URL {
        let key = Key(url: url, frames: frames, change: change, program: program)
        if !entries.contains(where: { $0.key == key }) {
            let job = folder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            entries.append(Entry(key: key, folder: job, task: Task.detached {
                try await Self.render(url, frames: frames, change: change, program: program, in: job)
            }))
            // A file being played can go: what is open stays readable.
            while entries.count > Self.kept, let old = entries.dropLast().firstIndex(where: { $0.waiting.isEmpty }) { remove(at: old) }
        }
        guard let index = entries.firstIndex(where: { $0.key == key }) else { throw CancellationError() }
        // The most recent last.
        var entry = entries.remove(at: index)
        let token = UUID()
        entry.waiting.insert(token)
        entries.append(entry)
        let task = entry.task
        do {
            let result = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                Task { await self.leave(key, token, cancelling: true) }
            }
            leave(key, token)
            return result
        } catch {
            leave(key, token)
            // Tried again next time.
            if let index = entries.firstIndex(where: { $0.key == key }), entries[index].task == task { remove(at: index) }
            throw error
        }
    }

    private func leave(_ key: Key, _ token: UUID, cancelling: Bool = false) {
        guard let index = entries.firstIndex(where: { $0.key == key }) else { return }
        entries[index].waiting.remove(token)
        if cancelling, entries[index].waiting.isEmpty { remove(at: index) }
    }

    private func remove(at index: Int) {
        let entry = entries.remove(at: index)
        entry.task.cancel()
        Task.detached {
            _ = await entry.task.result
            try? FileManager.default.removeItem(at: entry.folder)
        }
    }

    private static func render(_ url: URL, frames: Range<Int>?, change: PitchChange, program: PitchProgram, in folder: URL) async throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let input = folder.appending(path: "input.wav"), output = folder.appending(path: "output.wav")
        let (rate, channels) = try extract(url, frames: frames, to: input)
        try await program.run(input: input, output: output, change: change)
        try? FileManager.default.removeItem(at: input)
        let result = try AVAudioFile(forReading: output).processingFormat
        guard result.sampleRate == rate, Int(result.channelCount) == channels else { throw PitchProgramError.changedFormat(program.name) }
        return output
    }

    /// The frames of the file as a 32-bit float WAV, which every program reads. Returns its rate and channels.
    private static func extract(_ url: URL, frames: Range<Int>?, to output: URL) throws -> (Double, Int) {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let frames = (frames ?? 0..<Int(file.length)).clamped(to: 0..<Int(file.length))
        guard !frames.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        let writer = try WAVWriter(url: output, sampleRate: Int(format.sampleRate.rounded()), channels: Int(format.channelCount), encoding: .float32, description: "")
        let buffer = try file.makeBuffer(65536)
        file.framePosition = AVAudioFramePosition(frames.lowerBound)
        var remaining = frames.count
        while remaining > 0 {
            try Task.checkCancellation()
            try buffer.fill(from: file, limit: AVAudioFrameCount(min(remaining, 65536)))
            guard buffer.frameLength > 0 else { break }
            try writer.write(buffer)
            remaining -= Int(buffer.frameLength)
        }
        try writer.close()
        return (format.sampleRate, Int(format.channelCount))
    }
}
