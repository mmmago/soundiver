import AVFoundation

/// Where spotted WAV files are written for DAWs that reference files in place (Ableton Live, Logic Pro, REAPER).
enum SpottedFiles {
    static var folder: URL { URL.musicDirectory.appending(path: "Soundiver/Spotted", directoryHint: .isDirectory) }

    /// "Rain.wav", or "Rain 2.wav" when there is one already: clips spotted before still refer to it.
    static func newFile(named name: String, in directory: URL = folder) -> URL {
        let safe = name.asFileName
        var url = directory.appending(path: safe + ".wav")
        var number = 2
        while FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            url = directory.appending(path: "\(safe) \(number).wav")
            number += 1
        }
        return url
    }

    /// Renders `job` as a new file named after it, in 32-bit float, at `sampleRate` or the source's own, with all its channels once converted
    /// and their WAV mask. Nothing is left when it fails or is cancelled.
    @concurrent static func write(_ job: SpotJob, sampleRate: Double? = nil, in directory: URL = folder) async throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = try AVAudioFile(forReading: job.file)
        let sourceChannels = Int(source.processingFormat.channelCount)
        let channels = job.settings.channelCount(from: sourceChannels)
        let layout = job.settings.spottedChannels.isEmpty ? job.settings.conversion.layout(from: sourceChannels) : nil
        let url = newFile(named: job.name, in: directory)
        let part = Renderer.Part(url: url, sourceChannels: 0..<channels, channels: channels, speakers: layout?.waveMask ?? 0)
        do {
            try await Renderer.render(job.file, frames: job.frames, settings: job.settings, to: [part],
                                      as: .init(sampleRate: sampleRate ?? source.processingFormat.sampleRate, encoding: .float32),
                                      description: job.description)
            return url
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }
}
