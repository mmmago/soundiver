import CryptoKit
import Foundation
import Synchronization

/// The sounds of the plug-in's tracks, as files: a project only has their names, not the sounds, or each autosave would write them all again. Named after what is in them, a sound used
/// several times is there once. Never deleted: other projects may refer to them.
final class PluginSounds: Sendable {
    struct Sound: Codable, Equatable, Sendable {
        /// Of the track.
        var name: String
        /// "Rain-1f3a9c20.wav", in `folder`.
        var file: String
        /// `Speaker`, by number.
        var speakers: [Int]
    }

    static var folder: URL { URL.musicDirectory.appending(path: "Soundiver/Sampler", directoryHint: .isDirectory) }

    private let files = Mutex<[ObjectIdentifier: (sample: SampleData, file: String)]>([:])

    /// Writes it, unless it's already there. nil when it can't.
    func sound(_ sample: SampleData, name: String) -> Sound? {
        let speakers = sample.speakers.map(\.rawValue)
        // Two at once would write it twice.
        let file: String? = files.withLock { files in
            if let known = files[ObjectIdentifier(sample)], FileManager.default.fileExists(atPath: Self.path(known.file)) { return known.file }
            guard let file = try? Self.write(sample, name: name) else { return nil }
            files[ObjectIdentifier(sample)] = (sample, file)
            return file
        }
        return file.map { Sound(name: name, file: $0, speakers: speakers) }
    }

    func load(_ sound: Sound) throws -> SampleData {
        let file = Self.folder.appending(path: (sound.file as NSString).lastPathComponent)
        guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { throw PluginSoundError.missing(sound.file) }
        let sample = try SampleData(file: file, speakers: sound.speakers.compactMap(Speaker.init))
        files.withLock { $0[ObjectIdentifier(sample)] = (sample, file.lastPathComponent) }
        return sample
    }

    /// Those that nothing has any more are let go of. The files stay.
    func keepOnly(_ samples: [SampleData]) {
        let kept = Set(samples.map(ObjectIdentifier.init))
        files.withLock { files in files = files.filter { kept.contains($0.key) } }
    }

    private static func path(_ file: String) -> String { folder.appending(path: file).path(percentEncoded: false) }

    private static func write(_ sample: SampleData, name: String) throws -> String {
        var hash = SHA256()
        withUnsafeBytes(of: sample.sampleRate) { hash.update(bufferPointer: $0) }
        for channel in 0..<sample.channelCount { hash.update(bufferPointer: UnsafeRawBufferPointer(start: sample.samples(of: channel), count: sample.frames * MemoryLayout<Float>.stride)) }
        let digest = hash.finalize().prefix(6).map { String($0, radix: 16).leftPadded }.joined()
        let safe = String(name.asFileName.drop { $0 == "." }.prefix(80)), file = "\(safe)-\(digest).wav", url = folder.appending(path: file)
        guard !FileManager.default.fileExists(atPath: path(file)) else { return file }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Whole or not at all.
        let temporary = folder.appending(path: ".\(UUID().uuidString).wav")
        do {
            try sample.write(to: temporary)
            try FileManager.default.moveItem(at: temporary, to: url)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
        return file
    }
}

enum PluginSoundError: LocalizedError {
    case missing(String)

    var errorDescription: String? {
        switch self { case .missing(let file): "“\(file)” isn't in Music/Soundiver/Sampler any more. Put it back there and open the project again." }
    }
}

private extension String {
    var leftPadded: String { count == 1 ? "0" + self : self }
}
