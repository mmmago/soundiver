import Foundation

/// A word that was heard, and when, in seconds from the start of the file.
struct TranscriptWord: Codable, Equatable, Sendable {
    var text: String
    var start: Double
    var end: Double

    /// Words as the library keeps them: how many, when each one starts and ends, in milliseconds, then their texts, one per line.
    static func data(_ words: [TranscriptWord]) -> Data {
        let times = words.flatMap { [$0.start, $0.end] }.map { UInt32(clamping: Int(($0 * 1000).rounded())).littleEndian }
        var data = withUnsafeBytes(of: UInt32(words.count).littleEndian) { Data($0) }
        times.withUnsafeBytes { data.append(contentsOf: $0) }
        data.append(Data(words.map { $0.text.replacing("\n", with: " ") }.joined(separator: "\n").utf8))
        return data
    }

    static func words(from data: Data) -> [TranscriptWord] {
        data.withUnsafeBytes { bytes in
            func number(_ index: Int) -> Int { Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: index * 4, as: UInt32.self))) }
            guard bytes.count >= 4, case let count = number(0), bytes.count >= 4 + count * 8 else { return [] }
            let texts = bytes[(4 + count * 8)...].split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
            guard count > 0, texts.count == count else { return [] }
            return texts.enumerated().map { index, text in
                TranscriptWord(text: String(decoding: text, as: UTF8.self), start: Double(number(1 + index * 2)) / 1000, end: Double(number(2 + index * 2)) / 1000)
            }
        }
    }

    /// The recognizer's pieces, in order. A space before a piece (the transcriber's way) or after the one before it (dictation's)
    /// starts a word; otherwise the piece goes on with the word before it ("ce" "ci" → "ceci"). Punctuation alone goes with the word
    /// before it, without changing its time: dictation gives "?" a time of its own, after the silence.
    static func words(from tokens: [(text: String, start: Double, end: Double)]) -> [TranscriptWord] {
        var words: [TranscriptWord] = []
        var spaceAfterLast = true
        for token in tokens {
            let text = token.text.trimmingCharacters(in: .whitespacesAndNewlines)
            defer { if !token.text.isEmpty { spaceAfterLast = token.text.last?.isWhitespace == true } }
            guard !text.isEmpty else { continue }
            let spaceBefore = token.text.first?.isWhitespace == true
            if let last = words.indices.last, text.allSatisfy({ $0.isPunctuation }) {
                words[last].text += text
            } else if let last = words.indices.last, !spaceBefore, !spaceAfterLast {
                words[last].text += text
                words[last].end = max(words[last].end, token.end)
            } else {
                words.append(TranscriptWord(text: text, start: token.start, end: max(token.start, token.end)))
            }
        }
        return words
    }
}
