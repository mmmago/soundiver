import Foundation

/// Mono files that are the channels of one sound, named after their speaker as in film: "Rain.L.wav", "Rain.R.wav", "Rain.C.wav",
/// "Rain.LFE.wav" (or "Sw", "Sub"), "Rain.Ls.wav", "Rain.Rs.wav". The separator can also be "_", "-" or a space. They're heard, shown and spotted
/// as one file of the smallest format that has all of them (see `MultiMonoFile`), the speakers without a file silent.
struct MultiMonoGroup: Equatable, Sendable {
    /// What their names have in common: "Rain".
    let name: String
    let format: ChannelFormat
    /// One per channel of `format`, in its order. nil where no file is for that speaker.
    let files: [SoundFile?]

    var ids: Set<Int64> { Set(files.compactMap { $0?.id }) }

    /// nil unless every file is a different channel of the same sound, mono, at the same rate.
    init?(_ files: [SoundFile]) {
        guard (2...6).contains(files.count), let rate = files.first?.sampleRate, rate > 0,
              files.allSatisfy({ $0.channels == 1 && $0.sampleRate == rate }) else { return nil }
        var bySpeaker: [Speaker: SoundFile] = [:]
        var common: String?
        for file in files {
            guard let (name, speaker) = Self.split(file.name), bySpeaker[speaker] == nil,
                  common.map({ $0.caseInsensitiveCompare(name) == .orderedSame }) ?? true else { return nil }
            common = common ?? name
            bySpeaker[speaker] = file
        }
        let formats: [ChannelFormat] = [.stereo, .lrc, .quad, .surround50, .surround51]
        guard let common, let format = formats.first(where: { Set($0.speakers).isSuperset(of: bySpeaker.keys) }) else { return nil }
        name = common
        self.format = format
        self.files = format.speakers.map { bySpeaker[$0] }
    }

    /// "Rain.LFE.wav" → ("Rain", .lfe). nil when the name doesn't end with a speaker.
    static func split(_ fileName: String) -> (name: String, speaker: Speaker)? {
        let stem = (fileName as NSString).deletingPathExtension
        guard let separator = stem.lastIndex(where: { Self.separators.contains($0) }),
              let speaker = Self.speakers[stem[stem.index(after: separator)...].lowercased()] else { return nil }
        let name = String(stem[..<separator]).trimmingCharacters(in: CharacterSet(charactersIn: String(Self.separators)))
        return name.isEmpty ? nil : (name, speaker)
    }

    private static let separators: Set<Character> = [".", "_", "-", " "]
    private static let speakers: [String: Speaker] = [
        "l": .left, "r": .right, "c": .center, "lfe": .lfe, "sw": .lfe, "sub": .lfe, "ls": .leftSurround, "rs": .rightSurround,
    ]

    /// The same files for the same channels. Their other details, such as their waveform, can change in the meantime.
    static func == (a: Self, b: Self) -> Bool { a.format == b.format && a.files.map { $0?.id } == b.files.map { $0?.id } }
}
