import Foundation

/// How the menus of the columns are ordered.
enum FileColumnGroup: String, CaseIterable, Identifiable {
    case sound = "Sound", library = "Library", recording = "Recording", tags = "Tags", file = "Format and File"

    var id: Self { self }

    var columns: [FileColumn] {
        switch self {
        case .sound: FileColumn.standard
        case .library: [.category, .database, .manufacturer, .library, .folder, .path]
        case .recording: [.timecode, .frameRate, .scene, .take, .tape, .circled, .project, .trackNames, .notes, .originator, .originatorReference, .originationDate]
        case .tags: [.title, .keywords, .ucsCategory, .catID, .designer, .publisher, .microphone, .location, .artist, .genre, .year, .copyright, .comment, .software]
        case .file: [.bitDepth, .fileType, .encoding, .bitRate, .peak, .loudness, .fileSize, .created, .modified, .chunks]
        }
    }
}
