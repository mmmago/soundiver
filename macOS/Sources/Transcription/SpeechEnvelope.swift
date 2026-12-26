import Foundation

/// The level of a channel every 10 ms, kept as it's read, to put the recognizer's words where they are heard.
/// Its time ranges follow each other without gaps: a word takes in the silence before or after it ("celle-là" from the end of the
/// previous sentence). Each word is brought back to the loudest stretch of sound in its range.
final class SpeechEnvelope: @unchecked Sendable {
    static let window = 0.01
    /// Shorter silences are within a word ("p", "t").
    static let gap = 0.25

    private let lock = NSLock()
    private let framesPerWindow: Int
    /// How many windows of the file come before the part that is read.
    private let skipped: Int
    /// The highest sample of each window.
    private var levels: [Float] = []
    private var current: Float = 0
    private var filled = 0

    /// `start`: where the part that is read begins, in seconds.
    init(sampleRate: Double, start: Double = 0) {
        skipped = Int((start / Self.window).rounded())
        framesPerWindow = max(1, Int((sampleRate * Self.window).rounded()))
    }

    func append(_ samples: UnsafePointer<Float>, count: Int) {
        lock.lock(); defer { lock.unlock() }
        for index in 0..<count {
            current = max(current, abs(samples[index]))
            filled += 1
            if filled == framesPerWindow {
                levels.append(current)
                current = 0
                filled = 0
            }
        }
    }

    func refine(_ words: [TranscriptWord]) -> [TranscriptWord] {
        lock.lock(); defer { lock.unlock() }
        guard let threshold = threshold() else { return words }
        return words.map { refine($0, threshold: threshold) }
    }

    /// Between the background noise and the voice: from the quietest and loudest windows so far, in dB.
    private func threshold() -> Float? {
        guard levels.count >= 20 else { return nil }
        let sorted = levels.map { 20 * log10(max($0, 1e-6)) }.sorted()
        let floor = sorted[sorted.count / 10], loud = sorted[min(sorted.count - 1, sorted.count * 98 / 100)]
        guard loud - floor >= 10 else { return nil }
        return pow(10, (floor + max(6, (loud - floor) * 0.3)) / 20)
    }

    private func refine(_ word: TranscriptWord, threshold: Float) -> TranscriptWord {
        let first = max(0, Int(word.start / Self.window) - skipped), last = min(levels.count, Int((word.end / Self.window).rounded(.up)) - skipped)
        guard first < last else { return word }
        // The stretches of sound in its range, with their weight.
        var stretches: [(start: Int, end: Int, weight: Float)] = []
        let gapWindows = Int(Self.gap / Self.window)
        for index in first..<last where levels[index] >= threshold {
            if let previous = stretches.last, index - previous.end <= gapWindows {
                stretches[stretches.count - 1].end = index + 1
                stretches[stretches.count - 1].weight += levels[index]
            } else {
                stretches.append((index, index + 1, levels[index]))
            }
        }
        guard let loudest = stretches.max(by: { $0.weight < $1.weight }) else { return word }
        var refined = word
        refined.start = max(word.start, Double(skipped + loudest.start - 1) * Self.window)
        refined.end = min(word.end, Double(skipped + loudest.end + 1) * Self.window)
        return refined.start < refined.end ? refined : word
    }
}
