import AVFoundation
import CryptoKit

/// The files of a `MultiMonoGroup` side by side in one WAV, which is played, shown and spotted instead of them. Kept in the temporary
/// folder while the files don't change: the last few are reused.
enum MultiMonoFile {
    private static let folder = AppIdentity.temporaryFolder.appending(path: "MultiMono", directoryHint: .isDirectory)
    private static let kept = 4

    @concurrent static func make(_ group: MultiMonoGroup) async throws -> URL {
        let manager = FileManager.default
        let sources = group.files.map { $0?.url }
        let stamp = try sources.map { url -> String in
            guard let url else { return "-" }
            let values = try url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return "\(url.path(percentEncoded: false))|\(values.fileSize ?? 0)|\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)"
        }.joined(separator: "\n")
        let hash = SHA256.hash(data: Data(stamp.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        let url = folder.appending(path: "\(hash).wav")
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        if manager.fileExists(atPath: url.path(percentEncoded: false)) {
            try? manager.setAttributes([.modificationDate: Date.now], ofItemAtPath: url.path(percentEncoded: false))
            return url
        }
        removeOld()

        // Its own name: the same files may be combined again before a cancelled attempt has stopped.
        let partial = folder.appending(path: "\(hash)-\(UUID().uuidString).partial")
        defer { try? manager.removeItem(at: partial) }
        let files = try sources.map { try $0.map(AVAudioFile.init(forReading:)) }
        let rate = files.lazy.compactMap { $0?.processingFormat.sampleRate }.first ?? 48000
        let length = files.compactMap { $0.map { Int($0.length) } }.max() ?? 0
        // Lossless: 16 and 24-bit files fit in 24 bits without dither.
        let depths = group.files.compactMap { $0?.bitDepth }
        let encoding: WAVWriter.Encoding = depths.allSatisfy { (1...24).contains($0) } ? .int24 : .float32
        let description = group.files.lazy.compactMap { $0?.description }.first { !$0.isEmpty } ?? ""
        let writer = try WAVWriter(url: partial, sampleRate: Int(rate.rounded()), channels: files.count, encoding: encoding,
                                   description: description, speakers: group.format.waveMask)

        let block: AVAudioFrameCount = 65536
        guard let output = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: rate, channels: files.count), frameCapacity: block) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let inputs = try files.map { try $0?.makeBuffer(block) }
        var done = 0
        while done < length {
            try Task.checkCancellation()
            let count = min(Int(block), length - done)
            output.frameLength = AVAudioFrameCount(count)
            for (channel, (file, input)) in zip(files, inputs).enumerated() {
                let destination = output.floatChannelData![channel]
                // A speaker without a file, or a file shorter than the others, is silent.
                destination.update(repeating: 0, count: count)
                guard let file, let input else { continue }
                try input.fill(from: file, limit: AVAudioFrameCount(count))
                destination.update(from: input.floatChannelData![0], count: min(count, Int(input.frameLength)))
            }
            try writer.write(output)
            done += count
        }
        try writer.close()
        if !manager.fileExists(atPath: url.path(percentEncoded: false)) { try manager.moveItem(at: partial, to: url) }
        return url
    }

    /// The most recently used are kept. The one in use was used last.
    private static func removeOld() {
        let manager = FileManager.default
        guard let files = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        func date(_ file: URL) -> Date { (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        let made = files.filter { $0.pathExtension == "wav" }.sorted { date($0) > date($1) }
        for old in made.dropFirst(kept - 1) { try? manager.removeItem(at: old) }
    }
}
