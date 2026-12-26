import Foundation

/// What is said on one channel of a sound, in one language.
struct Transcript: Equatable, Sendable {
    /// The recognizer's language, "fr_BE".
    var language: String
    var words: [TranscriptWord] = [] { didSet { phrases = TranscriptPhrase.group(words) } }
    private(set) var phrases: [TranscriptPhrase] = []

    init(language: String, words: [TranscriptWord] = []) {
        self.language = language
        self.words = words
        phrases = TranscriptPhrase.group(words)
    }

    func text(of phrase: TranscriptPhrase) -> String {
        words[phrase.words].map(\.text).joined(separator: " ")
    }

    /// The phrase being said at `time`, in seconds.
    func phrase(at time: Double) -> Int? {
        phrases.firstIndex { $0.start <= time && time < $0.end }
    }

    /// The word being said at `time`: the last one started, within its phrase.
    func word(at time: Double, in phrase: TranscriptPhrase) -> Int? {
        phrase.words.last { words[$0].start <= time }
    }
}
