import Foundation

/// Finds the category of a sound from what is written about it, without reading the sound.
/// Sound libraries often describe their files as "Boat, Outboard - Small Boat: Start, Idle": the header, and its first word above all, says the most.
struct Categorizer: Sendable {
    private struct Vote { let category: Int, weight: Int }

    private enum Weight {
        static let strong = 3, usual = 2, weak = 1
        /// A library that says "Cartoon" or "Comedy" means the whole sound, whatever makes it: "Violin, Comedy".
        static let wholeSound = 8
        static let firstWord = 6, secondWord = 4, header = 3, lastWord = 2, text = 1
        /// One weak word in the middle of a sentence isn't enough.
        static let minimum = 2
    }

    private let votes: [String: [Vote]]
    private let codes: [String: Vote]

    /// Some libraries write a category in their file names: "1201_10_2 FOOT PackedSnow.wav". The vague ones weigh less than a good header.
    private static let codes: [(key: String, weight: Int, names: String)] = [
        ("aircraft", 12, "ARPL JET HELI"), ("alarms", 12, "BELL ALRM"), ("ambience", 8, "AMB TRFC"), ("animals", 10, "ANML HRS"),
        ("birds", 12, "BIRD"), ("boats", 12, "BOAT"), ("cartoon", 14, "CART"), ("creatures", 12, "MNST HORR"), ("creatures", 20, "DINO"),
        ("crowds", 12, "CRWD APPL"), ("doors", 10, "DOOR"), ("electronics", 8, "TLFN CMPT ELTR STTC BEEP"), ("explosions", 10, "EXPL FRWK"),
        ("fire", 10, "FIRE"), ("foley", 3, "FOLY CREK"), ("footsteps", 20, "FOOT"), ("guns", 10, "GUN"), ("household", 8, "HSHL"),
        ("human", 8, "HUMN DLOG"), ("impacts", 10, "CRSH FGHT BF"), ("impacts", 4, "IMPT"), ("industry", 6, "MACH IND SRVO MOTR CNST AIR"),
        ("industry", 3, "MECH"), ("metal", 8, "METL"), ("music", 8, "MX"), ("nature", 8, "STON"), ("scifi", 8, "SCIF"), ("scifi", 14, "LASR"),
        ("sports", 12, "SPRT"), ("trains", 12, "TRN"), ("vehicles", 8, "AUTO TRK VHCL"), ("water", 10, "WTR"), ("weapons", 12, "SWRD"),
        ("weather", 12, "WIND THN RAIN"), ("whooshes", 12, "WHSH SWSH"),
    ]

    init() {
        var votes: [String: [Vote]] = [:]
        for (index, category) in BuiltInCategory.all.enumerated() {
            for (words, weight) in [(category.strong, Weight.strong), (category.usual, Weight.usual), (category.weak, Weight.weak)] {
                for word in words.split(separator: " ") { votes[String(word), default: []].append(Vote(category: index, weight: weight)) }
            }
            if category.key == "cartoon" {
                for word in ["cartoon", "comedy"] { votes[word] = [Vote(category: index, weight: Weight.wholeSound)] }
            }
        }
        self.votes = votes
        let indices = Dictionary(uniqueKeysWithValues: BuiltInCategory.all.enumerated().map { ($1.key, $0) })
        codes = Dictionary(uniqueKeysWithValues: Self.codes.flatMap { code in
            code.names.split(separator: " ").map { (String($0), Vote(category: indices[code.key]!, weight: code.weight)) }
        })
    }

    /// The index in `BuiltInCategory.all`, or nil when the words don't say. `folder` is the path in the database.
    func category(description: String, name: String, folder: String) -> Int? {
        var scores = [Int](repeating: 0, count: BuiltInCategory.all.count)
        let (header, text) = Self.split(description)
        let headerWords = Self.words(header)
        let textWords = Self.words(text)
        add(headerWords, to: &scores) { [Weight.firstWord, Weight.secondWord][safe: $0] ?? Weight.header }
        add(textWords, to: &scores) { $0 >= textWords.count - 2 ? Weight.lastWord : Weight.text }
        // The code is the second word of the name, after a number.
        let nameParts = name.split(separator: " ", maxSplits: 2)
        if nameParts.count == 3, nameParts[0].contains("_"), let vote = codes[String(nameParts[1])] { scores[vote.category] += vote.weight }
        // A name or a folder says less than a description, but it is all there is for some files.
        let isAlone = headerWords.isEmpty && textWords.isEmpty
        if isAlone || scores.allSatisfy({ $0 < Weight.minimum }) {
            add(Self.words((name as NSString).deletingPathExtension), to: &scores) { $0 == 0 ? 3 : 2 }
            for part in folder.split(separator: "/").suffix(2) { add(Self.words(String(part)), to: &scores) { _ in 2 } }
        }
        guard let best = scores.max(), best >= Weight.minimum else { return nil }
        return scores.firstIndex(of: best)
    }

    private func add(_ words: [String], to scores: inout [Int], position: (Int) -> Int) {
        // A word said twice counts once.
        var seen: Set<String> = []
        for (index, word) in words.enumerated() {
            if index + 1 < words.count, let pair = find(word + "_" + words[index + 1]), seen.insert(pair).inserted {
                for vote in votes[pair]! { scores[vote.category] += vote.weight * position(index) }
            }
            if let found = find(word), seen.insert(found).inserted {
                for vote in votes[found]! { scores[vote.category] += vote.weight * position(index) }
            }
        }
    }

    /// The word as it is in the list: plurals are tried in the singular.
    private func find(_ word: String) -> String? {
        if votes[word] != nil { return word }
        guard word.count > 3, word.hasSuffix("s") else { return nil }
        let singular = String(word.dropLast())
        if votes[singular] != nil { return singular }
        guard word.hasSuffix("es") else { return nil }
        let stem = String(word.dropLast(2))
        return votes[stem] != nil ? stem : nil
    }

    /// What comes before " - " or ":", when it is short enough for a header.
    private static func split(_ description: String) -> (header: String, text: String) {
        let ends = [description.range(of: " -"), description.range(of: ":")].compactMap { $0 }
        guard let end = ends.min(by: { $0.lowerBound < $1.lowerBound }),
              description.distance(from: description.startIndex, to: end.lowerBound) <= 45 else { return ("", description) }
        return (String(description[..<end.lowerBound]), String(description[end.upperBound...]))
    }

    static func words(_ text: String) -> [String] {
        LibraryStore.splitCamelCase(text).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter }.filter { $0.count > 1 }.map(String.init)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
