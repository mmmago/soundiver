import Foundation

/// A column of the file list. Which ones are shown, and in which order, is chosen by the user (`FileColumnChoices`); the first seven are there at first.
/// The others are the lines of the panel's "Metadata" (`MetadataField`, of the same name). To add one: a case here, its place in `FileColumnGroup`, its text or its view, and its sort if it has one.
enum FileColumn: String, CaseIterable, Identifiable, Sendable {
    case mark, name, waveform, duration, channels, sampleRate, description
    case category, database, manufacturer, library, folder, path
    case timecode, frameRate, scene, take, tape, circled, project, trackNames, notes, originator, originatorReference, originationDate
    case title, keywords, ucsCategory, catID, designer, publisher, microphone, location, artist, genre, year, copyright, comment, software
    case bitDepth, fileType, encoding, bitRate, peak, loudness, fileSize, created, modified, chunks

    /// Those shown at first, in order.
    static let standard: [FileColumn] = [.mark, .name, .waveform, .duration, .channels, .sampleRate, .description]

    var id: Self { self }

    /// The line of the panel that says the same, for those that aren't there at first.
    var field: MetadataField? { Self.standard.contains(self) ? nil : MetadataField(rawValue: rawValue) }

    /// In the header, where there is little room.
    var title: String {
        switch self {
        case .mark: "•"
        case .name: "Name"
        case .waveform: "Waveform"
        case .duration: "Duration"
        case .channels: "Ch"
        case .sampleRate: "Rate"
        case .description: "Description"
        case .timecode: "Original TC"
        case .bitDepth: "Bits"
        case .fileType: "Type"
        case .originatorReference: "Originator Ref."
        case .fileSize: "Size"
        case .peak: "Peak"
        default: field?.title ?? rawValue
        }
    }

    /// In the menus.
    var longTitle: String {
        switch self {
        case .mark: "• (Mark)"
        case .channels: "Channels"
        case .sampleRate: "Sample Rate"
        case .timecode: "Original TC"
        default: field?.title ?? title
        }
    }

    var help: String { field?.help ?? "" }

    var width: (ideal: CGFloat, min: CGFloat, max: CGFloat) {
        switch self {
        case .mark: (24, 24, 24)
        case .name: (270, 100, 900)
        case .waveform: (190, 60, 600)
        case .duration: (74, 60, 120)
        case .channels: (36, 30, 60)
        case .sampleRate: (66, 50, 100)
        case .description: (360, 80, 3000)
        case .timecode: (96, 70, 200)
        case .scene, .take, .circled, .year, .bitDepth: (60, 40, 300)
        case .fileSize, .bitRate, .peak, .frameRate: (84, 50, 300)
        case .path, .folder, .chunks, .notes, .trackNames, .keywords, .comment: (240, 60, 3000)
        case .loudness: (210, 60, 600)
        case .created, .modified, .originationDate: (150, 70, 400)
        default: (130, 50, 1500)
        }
    }

    var sort: FileSort? {
        switch self {
        case .mark: .marked
        // In the waveforms' data: the library can't order by them.
        case .waveform, .peak: nil
        default: FileSort(rawValue: rawValue)
        }
    }

    /// How it's sorted on the first click: the marked files come first.
    var sortsAscending: Bool { self != .mark }

    var isNumeric: Bool { [.duration, .channels, .sampleRate, .bitDepth, .fileSize, .bitRate, .peak].contains(self) }

    /// Digits as wide as each other, so that they line up from one row to the next.
    var hasMonospacedDigits: Bool { isNumeric || self == .timecode }

    /// Whether what it says is only in the file: read once, in the background, as soon as a column needs it (`DetailsQueue`).
    var isInFile: Bool {
        switch self {
        case .mark, .name, .waveform, .duration, .channels, .sampleRate, .description, .category, .database, .manufacturer, .library, .folder, .path,
             .bitDepth, .bitRate, .peak, .fileSize, .modified: false
        default: true
        }
    }

    /// The columns that were there at first only need the file.
    func text(for file: SoundFile) -> String { text(for: file, categoryName: nil, database: nil) }

    /// "" for what the file doesn't have.
    func text(for file: SoundFile, categoryName: String?, database: SoundDatabase?) -> String {
        switch self {
        case .name: file.name
        case .mark, .waveform: ""
        case .duration: file.duration > 0 ? TimeText.string(file.duration, decimals: file.duration < 60 ? 2 : 0) : "–"
        case .channels: file.channels > 0 ? String(file.channels) : "–"
        case .sampleRate: file.sampleRate > 0 ? "\((file.sampleRate / 1000).formatted(.number.precision(.fractionLength(0...1)))) kHz" : "–"
        case .description: file.description
        case .bitDepth: file.bitDepth > 0 ? String(file.bitDepth) : "–"
        case .fileSize: file.size > 0 ? ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file) : "–"
        case .bitRate: file.size > 0 && file.duration > 0 ? "\(Int((Double(file.size) * 8 / file.duration / 1000).rounded()).formatted()) kbps" : "–"
        case .modified: file.modified.map(Self.text) ?? ""
        case .created: file.details?[.created].flatMap(Double.init).map { Self.text(Date(timeIntervalSince1970: $0)) } ?? ""
        default: field.flatMap { MetadataText(file: file, details: SoundDetails(values: file.details ?? [:]), categoryName: categoryName, database: database).value($0) } ?? ""
        }
    }

    private static func text(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .shortened) }
}
