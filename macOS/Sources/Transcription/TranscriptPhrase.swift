import Foundation

/// Words said in one go: what is shown together, as a subtitle.
struct TranscriptPhrase: Equatable, Sendable {
    /// In the transcript's words.
    let words: Range<Int>
    let start: Double
    let end: Double

    /// A silence this long, in seconds, starts another phrase.
    static let pause = 0.7
    static let longest = 14

    /// After a pause, the end of a sentence, or `longest` words.
    static func group(_ words: [TranscriptWord]) -> [TranscriptPhrase] {
        var phrases: [TranscriptPhrase] = []
        var first = 0
        for index in words.indices {
            let isLast = index == words.count - 1
            let ends = isLast || words[index + 1].start - words[index].end >= pause || index - first + 1 >= longest
                || words[index].text.last.map { ".?!…".contains($0) } == true
            if ends {
                phrases.append(TranscriptPhrase(words: first..<index + 1, start: words[first].start, end: words[index].end))
                first = index + 1
            }
        }
        return phrases
    }
}
