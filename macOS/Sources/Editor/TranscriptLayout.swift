import CoreGraphics

/// Where the words of a transcript go in the band over the waveform.
/// Each phrase starts where it's said. Its words follow at their own time, or right after the word before, as long as they start
/// within the phrase: the rest is "…". Zoomed in, every word is where it's said. The active phrase, the one being heard, is a subtitle:
/// all of it, on top, starting where it's said if there's room.
struct TranscriptLayout: Equatable {
    struct Word: Equatable {
        let index: Int
        let x: CGFloat
        let width: CGFloat
    }

    struct Subtitle: Equatable {
        let phrase: Int
        let words: [Word]
        var frame: (minX: CGFloat, maxX: CGFloat) { (words.first?.x ?? 0, words.last.map { $0.x + $0.width } ?? 0) }

        static func == (a: Self, b: Self) -> Bool { a.phrase == b.phrase && a.words == b.words }
    }

    private(set) var words: [Word] = []
    /// Where a phrase was cut.
    private(set) var ellipses: [CGFloat] = []
    private(set) var subtitle: Subtitle?

    static let gap: CGFloat = 8

    /// `x` gives the position of a time, in seconds. `measure` the width of a word.
    init(_ transcript: Transcript, width: CGFloat, active: Int?, x: (Double) -> CGFloat, measure: (String) -> CGFloat, space: CGFloat, ellipsis: CGFloat) {
        if let active, transcript.phrases.indices.contains(active) {
            let phrase = transcript.phrases[active]
            let widths = phrase.words.map { measure(transcript.words[$0].text) }
            let total = widths.reduce(0, +) + space * CGFloat(max(0, widths.count - 1))
            var left = min(x(phrase.start), width - total - 2).clamped(2, .infinity)
            var placed: [Word] = []
            for (index, wordWidth) in zip(phrase.words, widths) {
                placed.append(Word(index: index, x: left, width: wordWidth))
                left += wordWidth + space
            }
            subtitle = Subtitle(phrase: active, words: placed)
        }
        let covered = subtitle.map { ($0.frame.minX - Self.gap, $0.frame.maxX + Self.gap) }

        var used = -CGFloat.infinity
        for (number, phrase) in transcript.phrases.enumerated() where number != active {
            let start = x(phrase.start), end = x(phrase.end)
            guard end >= 0, start <= width else { continue }
            var left = max(start, used + Self.gap)
            var isCut = false
            var placedAny = false
            for index in phrase.words {
                let word = transcript.words[index]
                let wordWidth = measure(word.text)
                left = max(left, x(word.start))
                // Only where it's said, and never under the subtitle.
                let fits = left <= max(end, x(word.start)) && left + wordWidth <= width
                    && covered.map { left + wordWidth < $0.0 || left > $0.1 } ?? true
                guard fits else {
                    isCut = true
                    break
                }
                words.append(Word(index: index, x: left, width: wordWidth))
                left += wordWidth + space
                placedAny = true
            }
            guard placedAny else { continue }
            if isCut, left + ellipsis <= width, covered.map({ left + ellipsis < $0.0 || left > $0.1 }) ?? true {
                ellipses.append(left)
                left += ellipsis
            }
            used = left - space
        }
    }

    /// The word drawn at `x`.
    func word(at x: CGFloat) -> Int? {
        let all = (subtitle?.words ?? []) + words
        return all.first { x >= $0.x - 2 && x <= $0.x + $0.width + 2 }?.index
    }
}
