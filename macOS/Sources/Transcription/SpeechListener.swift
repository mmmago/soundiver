import AVFoundation
import SoundAnalysis

/// Finds the voices on one channel, with macOS's own sound classifier.
final class SpeechListener: NSObject, SNResultsObserving {
    /// Low on purpose: a passage too many only takes time, one too few is never found.
    private static let threshold = 0.2
    private static let voices = ["speech", "shout", "yell", "whispering", "chatter", "babble", "singing", "rapping", "children_shouting"]

    /// In seconds.
    private(set) var found: [Range<Double>] = []
    private let analyzer: SNAudioStreamAnalyzer
    private var error: (any Error)?

    init(format: AVAudioFormat) throws {
        analyzer = SNAudioStreamAnalyzer(format: format)
        super.init()
        let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
        request.windowDuration = CMTime(seconds: SpeechDetector.window, preferredTimescale: 16000)
        request.overlapFactor = 0
        try analyzer.add(request, withObserver: self)
    }

    func listen(_ block: AVAudioPCMBuffer, at position: AVAudioFramePosition) { analyzer.analyze(block, atAudioFramePosition: position) }

    /// After it, everything has been found.
    func finish() throws {
        analyzer.completeAnalysis()
        if let error { throw error }
    }

    func request(_ request: any SNRequest, didProduce result: any SNResult) {
        guard let result = result as? SNClassificationResult,
              Self.voices.contains(where: { result.classification(forIdentifier: $0)?.confidence ?? 0 >= Self.threshold }) else { return }
        found.append(result.timeRange.start.seconds..<result.timeRange.end.seconds)
    }

    func request(_ request: any SNRequest, didFailWithError error: any Error) { self.error = error }
}
