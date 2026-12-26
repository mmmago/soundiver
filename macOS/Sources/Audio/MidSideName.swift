import Foundation

/// Tells MS recordings by their name: "MS" as a word of its own, such as "Forest_MS.wav", "Rain MS 02.wav", "AmbForestMS.wav" or "forest_ms.wav".
enum MidSideName {
    static func matches(_ fileName: String) -> Bool {
        let words = words(in: (fileName as NSString).deletingPathExtension)
        return words.indices.contains { index in
            // "ms" after a number is milliseconds, as in "Delay 120ms".
            words[index] == "MS" || words[index] == "ms" && !(index > 0 && words[index - 1].allSatisfy(\.isNumber))
        }
    }

    /// Letters and numbers apart, and a new word at a capital that starts one: "AmbForestMS02" → Amb, Forest, MS, 02; "MSForest" → MS, Forest.
    static func words(in name: String) -> [Substring] {
        let characters = Array(name.indices)
        var words: [Substring] = []
        var start: String.Index?
        for (position, index) in characters.enumerated() {
            let character = name[index]
            let isPart = character.isLetter || character.isNumber
            if let begun = start, position > 0 {
                let last = name[characters[position - 1]]
                let next = position + 1 < characters.count ? name[characters[position + 1]] : nil
                let isBoundary = !isPart || last.isLetter != character.isLetter
                    || last.isLowercase && character.isUppercase
                    || last.isUppercase && character.isUppercase && next?.isLowercase == true
                if isBoundary {
                    words.append(name[begun..<index])
                    start = nil
                }
            }
            if start == nil, isPart { start = index }
        }
        if let begun = start { words.append(name[begun...]) }
        return words
    }
}
