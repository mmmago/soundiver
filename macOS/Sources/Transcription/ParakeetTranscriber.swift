import AVFoundation

/// One channel of a file, given to the detector of voices block by block, and to Parakeet passage by passage.
enum ParakeetTranscriber {
    static func run(_ url: URL, channel: Int, passage: Range<Double>?, update: @escaping (TranscriptionUpdate) -> Void) throws {
        guard ParakeetModel.isInstalled else { throw TranscriptionError.notDownloaded(Locale(identifier: TranscriptionEngine.parakeetLanguage)) }
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat, rate = format.sampleRate
        guard channel < Int(format.channelCount) else { throw TranscriptionError.noChannel(channel) }
        guard let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32768) else { throw TranscriptionError.unavailable }
        var end = file.length
        if let passage {
            let first = AVAudioFramePosition((passage.lowerBound * rate).rounded()).clamped(0, file.length)
            end = AVAudioFramePosition((passage.upperBound * rate).rounded()).clamped(first, file.length)
            file.framePosition = first
        }
        let start = Double(file.framePosition) / rate
        let envelope = SpeechEnvelope(sampleRate: rate, start: start)
        let detector = try VoiceDetector(sampleRate: rate) { samples, count, from in
            try Task.checkCancellation()
            let words = envelope.refine(try Parakeet.shared.words(in: samples, count: count, start: start + from))
            if !words.isEmpty { update(.words(words)) }
        }
        while file.framePosition < end {
            try Task.checkCancellation()
            block.frameLength = 0
            try file.read(into: block, frameCount: min(block.frameCapacity, AVAudioFrameCount(end - file.framePosition)))
            let count = Int(block.frameLength)
            guard count > 0, let samples = block.floatChannelData?[channel] else { break }
            envelope.append(samples, count: count)
            try detector.listen(samples, count: count)
            update(.progress(Double(file.framePosition) / Double(max(1, file.length))))
        }
        try detector.finish()
        try Task.checkCancellation()
    }
}
