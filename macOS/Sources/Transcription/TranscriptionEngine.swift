/// What writes down the words.
enum TranscriptionEngine: String, CaseIterable, Identifiable {
    /// macOS's own recognizer, which has a model for each language.
    case macOS
    /// NVIDIA's model, which the user installs.
    case parakeet

    /// What the library and the rest of the app have as the language of Parakeet's words: "several languages", in ISO 639. It knows all of its languages at once,
    /// and finds the one that is spoken.
    nonisolated static let parakeetLanguage = "mul"

    /// Before macOS 26, there is only Parakeet.
    static let available: [Self] = if #available(macOS 26, *) { allCases } else { [.parakeet] }

    /// The one that transcribes in `language`.
    init(language: String) { self = language == Self.parakeetLanguage ? .parakeet : .macOS }

    /// The language of a file: `own`, the one chosen for it, or else that of every file. With Parakeet, there is nothing to choose.
    static func language(own: String?, default language: String) -> String {
        Self(language: language) == .parakeet ? language : own ?? language
    }

    var id: Self { self }
    var title: String {
        switch self {
        case .macOS: "macOS"
        case .parakeet: "Parakeet"
        }
    }
}
