import Foundation

/// The places of a transcript where a text is said, and the one the playhead was brought to.
/// Its words are found in a row, whatever their case, accents and punctuation; the last one may only be started ("mot" finds "Moteur!").
struct TranscriptSearch: Equatable, Sendable {
    var text = ""
    /// The words of each, in the transcript's words.
    private(set) var places: [ClosedRange<Int>] = []
    /// The first word of each.
    var matches: [Int] { places.map(\.lowerBound) }
    /// In `matches`. nil until one is gone to.
    private(set) var current: Int?

    /// The word to go to.
    var word: Int? { current.map { places[$0].lowerBound } }

    /// Once the transcript or the text has changed. The current place is kept while it's still found.
    mutating func update(in transcript: Transcript?) {
        let word = word
        places = transcript.map { Self.places(of: text, in: $0.words) } ?? []
        current = word.flatMap { word in places.firstIndex { $0.lowerBound == word } }
    }

    mutating func forget() { current = nil }

    mutating func goToFirst() { current = places.isEmpty ? nil : 0 }

    /// The next one, or the one before, from the last to the first and back. false when nothing is found.
    mutating func step(forward: Bool) -> Bool {
        guard !places.isEmpty else { return false }
        if let current {
            self.current = (current + (forward ? 1 : places.count - 1)) % places.count
        } else {
            current = forward ? 0 : places.count - 1
        }
        return true
    }

    static func matches(of text: String, in transcript: Transcript) -> [Int] {
        places(of: text, in: transcript.words).map(\.lowerBound)
    }

    /// The words of each place, from the first to the last.
    static func places(of text: String, in words: [TranscriptWord]) -> [ClosedRange<Int>] {
        let wanted = pieces(text)
        guard let last = wanted.last else { return [] }
        let said = words.enumerated().flatMap { index, word in pieces(word.text).map { (text: $0, word: index) } }
        guard said.count >= wanted.count else { return [] }
        var places: [ClosedRange<Int>] = []
        for start in 0...(said.count - wanted.count) {
            let isFound = said[start + wanted.count - 1].text.hasPrefix(last)
                && wanted.indices.dropLast().allSatisfy { said[start + $0].text == wanted[$0] }
            if isFound, places.last?.lowerBound != said[start].word { places.append(said[start].word...said[start + wanted.count - 1].word) }
        }
        return places
    }

    /// "L'Œuvre," is "l" and "oeuvre".
    static func pieces(_ text: String) -> [String] {
        // Most words, much faster.
        if text.utf8.allSatisfy({ $0 < 128 }) {
            return text.lowercased().utf8.split { !(97...122).contains($0) && !(48...57).contains($0) }.map { String(Substring($0)) }
        }
        return text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "œ", with: "oe")
            .replacingOccurrences(of: "æ", with: "ae")
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }
}
