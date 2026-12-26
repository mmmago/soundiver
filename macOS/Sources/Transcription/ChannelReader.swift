import AVFoundation
import Speech

/// One channel of a file, in the recognizer's format, read as the recognizer asks for it: the file is never all in memory.
@available(macOS 26, *)
struct ChannelReader: AsyncSequence, Sendable {
    typealias Element = AnalyzerInput

    let url: URL
    let channel: Int
    let format: AVAudioFormat
    /// The only part to read, in seconds. nil: the whole file.
    var passage: Range<Double>?
    /// Gets the level of what is read.
    let envelope: SpeechEnvelope?
    /// How much has been read, from 0 to 1.
    let progress: @Sendable (Double) -> Void

    func makeAsyncIterator() -> Iterator { Iterator(self) }

    /// Only used by the analyzer, one call after the other.
    final class Iterator: AsyncIteratorProtocol, @unchecked Sendable {
        private static let blockFrames: AVAudioFrameCount = 32768

        private let reader: ChannelReader
        private var file: AVAudioFile?
        private var block: AVAudioPCMBuffer?
        private var mono: AVAudioPCMBuffer?
        private var converter: AVAudioConverter?
        private var isFinished = false
        /// In frames.
        private var end: AVAudioFramePosition = 0
        /// Where the first block of a passage is in the file: the words get their time from it.
        private var start: CMTime?

        init(_ reader: ChannelReader) { self.reader = reader }

        func next() async throws -> AnalyzerInput? {
            guard !isFinished else { return nil }
            try Task.checkCancellation()
            if file == nil { try open() }
            defer { start = nil }
            return try convertBlock().map { AnalyzerInput(buffer: $0, bufferStartTime: start) }
        }

        private func open() throws {
            let file = try AVAudioFile(forReading: reader.url)
            let processing = file.processingFormat
            guard reader.channel < Int(processing.channelCount) else { throw TranscriptionError.noChannel(reader.channel) }
            guard let monoFormat = AVAudioFormat(standardFormatWithSampleRate: processing.sampleRate, channels: 1),
                  let converter = AVAudioConverter(from: monoFormat, to: reader.format),
                  let block = AVAudioPCMBuffer(pcmFormat: processing, frameCapacity: Self.blockFrames),
                  let mono = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: Self.blockFrames) else {
                throw TranscriptionError.unavailable
            }
            self.file = file
            self.block = block
            self.mono = mono
            self.converter = converter
            end = file.length
            if let passage = reader.passage {
                let first = AVAudioFramePosition((passage.lowerBound * processing.sampleRate).rounded()).clamped(0, file.length)
                end = AVAudioFramePosition((passage.upperBound * processing.sampleRate).rounded()).clamped(first, file.length)
                file.framePosition = first
                let rate = reader.format.sampleRate
                start = CMTime(value: CMTimeValue((Double(first) / processing.sampleRate * rate).rounded()), timescale: CMTimeScale(rate))
            }
        }

        /// The next block of the channel, converted. nil at the end of the file.
        private func convertBlock() throws -> AVAudioPCMBuffer? {
            guard let file, let block, let mono, let converter else { return nil }
            var reachedEnd = false
            defer { if reachedEnd { isFinished = true } }
            let ratio = reader.format.sampleRate / mono.format.sampleRate
            let capacity = AVAudioFrameCount((Double(Self.blockFrames) * ratio).rounded(.up)) + 64
            guard let output = AVAudioPCMBuffer(pcmFormat: reader.format, frameCapacity: capacity) else { return nil }
            var readError: Error?
            let status = converter.convert(to: output, error: nil) { _, inputStatus in
                if reachedEnd || file.framePosition >= self.end {
                    reachedEnd = true
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                do {
                    block.frameLength = 0
                    try file.read(into: block, frameCount: Swift.min(Self.blockFrames, AVAudioFrameCount(self.end - file.framePosition)))
                } catch {
                    readError = error
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                let frames = Int(block.frameLength)
                guard frames > 0, let source = block.floatChannelData?[self.reader.channel], let target = mono.floatChannelData?[0] else {
                    reachedEnd = true
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                target.update(from: source, count: frames)
                self.reader.envelope?.append(source, count: frames)
                mono.frameLength = block.frameLength
                self.reader.progress(Double(file.framePosition) / Double(Swift.max(1, file.length)))
                inputStatus.pointee = .haveData
                return mono
            }
            if let readError { throw readError }
            if status == .error { throw TranscriptionError.unavailable }
            if status == .endOfStream { reachedEnd = true }
            return output.frameLength > 0 ? output : nil
        }
    }
}
