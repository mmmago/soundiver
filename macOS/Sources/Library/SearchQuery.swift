import Foundation

/// The text of the search field: the words to find, and those with a "-" before them, whose sounds are left out.
struct SearchQuery: Equatable, Sendable {
    /// Every one of them has to be there, at the start of a word.
    private(set) var included: [String] = []
    /// None of them can be there. "-door-slam" is one, of two words in a row: they leave out what the same words would find.
    private(set) var excluded: [[String]] = []

    /// The minus and the dashes a keyboard or a paste can give in its place.
    private static let dashes: Set<Character> = ["-", "–", "—", "−"]

    init(_ text: String) {
        for part in text.split(whereSeparator: \.isWhitespace) {
            // Elsewhere than before a word, a dash only separates: "door-slam", "door - slam".
            let words = part.split { !$0.isLetter && !$0.isNumber }.map(String.init)
            if let first = part.first, Self.dashes.contains(first) {
                guard !words.isEmpty else { continue }
                excluded.append(words)
            } else {
                included += words
            }
        }
    }

    /// Nothing to find nor to leave out.
    var isEmpty: Bool { included.isEmpty && excluded.isEmpty }

    /// What to look for in the library's index, or nil for every file.
    var includedMatch: String? {
        included.isEmpty ? nil : included.map { "\"\($0)\"*" }.joined(separator: " ")
    }

    /// What to take out of it, or nil for nothing.
    var excludedMatch: String? {
        excluded.isEmpty ? nil : excluded.map { "\"" + $0.joined(separator: " ") + "\"*" }.joined(separator: " OR ")
    }
}
