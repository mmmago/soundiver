import Foundation

/// A line of the panel's "Metadata" pane. Each one is shown or not, in the user's order (`MetadataFieldChoices`, the "…" menu).
/// A field the sound has no value for isn't shown. The order of the cases is the order by default; a case added later comes last.
enum MetadataField: String, CaseIterable, Identifiable, Sendable {
    case artwork, name, description, category, manufacturer, library, title, keywords, ucsCategory, catID, notes, designer, publisher
    case microphone, location, artist, genre, year, copyright
    case fileType, encoding, sampleRate, bitDepth, channels, trackNames, duration, fileSize, bitRate, peak, loudness
    case timecode, frameRate, originator, originatorReference, originationDate, scene, take, tape, project, circled
    case software, comment, marked, database, folder, path, created, modified, chunks

    var id: Self { self }

    var title: String {
        switch self {
        case .artwork: "Artwork"
        case .name: "Name"
        case .description: "Description"
        case .category: "Category"
        case .manufacturer: "Manufacturer"
        case .library: "Library"
        case .title: "Title"
        case .keywords: "Keywords"
        case .ucsCategory: "UCS Category"
        case .catID: "CatID"
        case .notes: "Notes"
        case .designer: "Designer"
        case .publisher: "Publisher"
        case .microphone: "Microphone"
        case .location: "Location"
        case .artist: "Artist"
        case .genre: "Genre"
        case .year: "Year"
        case .copyright: "Copyright"
        case .fileType: "Audio File Type"
        case .encoding: "Encoding"
        case .sampleRate: "Sample Rate"
        case .bitDepth: "Bit Depth"
        case .channels: "Channels"
        case .trackNames: "Track Names"
        case .duration: "Duration"
        case .fileSize: "File Size"
        case .bitRate: "Bit Rate"
        case .peak: "Peak Level"
        case .loudness: "Loudness"
        case .timecode: "Timecode"
        case .frameRate: "Frame Rate"
        case .originator: "Originator"
        case .originatorReference: "Originator Reference"
        case .originationDate: "Recorded"
        case .scene: "Scene"
        case .take: "Take"
        case .tape: "Tape"
        case .project: "Project"
        case .circled: "Circled"
        case .software: "Software"
        case .comment: "Comment"
        case .marked: "Marked"
        case .database: "Database"
        case .folder: "Folder"
        case .path: "Path"
        case .created: "Created"
        case .modified: "Modified"
        case .chunks: "Chunks"
        }
    }

    /// Where it's read, in the "…" menu.
    var help: String {
        switch self {
        case .artwork: "The picture embedded in the file (MP3, M4A, FLAC…)"
        case .description: "The description of the list: yours, or else the file's"
        case .category: "The Soundiver category of the sound"
        case .manufacturer: "The first folder of its database, as in “Libraries”"
        case .library: "The folder in its manufacturer's, as in “Libraries”, or else the one named in the file (iXML, RIFF INFO, album)"
        case .title: "UCS FX name or track title, RIFF INFO or tag title"
        case .keywords, .ucsCategory, .catID, .designer, .publisher, .microphone, .location: "From the file's iXML (UCS, ASWG) or RIFF INFO"
        case .notes: "The recorder's or the designer's notes (iXML, BWF)"
        case .artist, .genre, .year, .copyright, .software, .comment: "From RIFF INFO, AIFF or the file's tags"
        case .encoding: "PCM integer or floating point, or the codec"
        case .trackNames: "The names a recorder gave the channels"
        case .bitRate: "Of the file, audio and metadata"
        case .peak: "The loudest sample, from the waveform"
        case .loudness: "Integrated loudness, range and true peak written in BWF (version 2)"
        case .timecode: "Where the sound starts, from BWF's time reference"
        case .frameRate: "The recorder's timecode rate (iXML)"
        case .originator, .originatorReference, .originationDate: "BWF (bext)"
        case .scene, .take, .tape, .project, .circled: "The recorder's fields (iXML, BWF)"
        case .marked: "Marked in the list"
        case .chunks: "The chunks of a WAV or an AIFF, in their order"
        default: ""
        }
    }

    /// Before the user chooses.
    var isShownByDefault: Bool {
        switch self {
        case .artwork, .description, .category, .manufacturer, .library, .fileType, .sampleRate, .bitDepth, .channels, .duration, .fileSize,
             .timecode, .originator, .keywords: true
        default: false
        }
    }
}
