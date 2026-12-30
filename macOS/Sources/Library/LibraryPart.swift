/// What takes room in the library file.
enum LibraryPart: CaseIterable, Sendable {
    case waveforms, sounds, search, universe, transcripts, columns, changes, free

    /// The part that a table or an index of the library belongs to.
    init(table name: String) {
        self = switch name {
        case "peaks": .waveforms
        case "features": .universe
        case "details": .columns
        case _ where name.hasPrefix("files_search"): .search
        case _ where name.contains("transcri"): .transcripts
        default: .sounds
        }
    }

    var title: String {
        switch self {
        case .waveforms: "Waveforms"
        case .sounds: "Sounds"
        case .search: "Search"
        case .universe: "Universe"
        case .transcripts: "Transcripts"
        case .columns: "Columns"
        case .changes: "Last changes"
        case .free: "Free"
        }
    }

    var note: String {
        switch self {
        case .waveforms: "The small waveforms of the list. The big one, at the bottom, is never kept."
        case .sounds: "The names, folders, descriptions, categories and marks of the sounds."
        case .search: "The index of the words in the names and descriptions."
        case .universe: "What each sound sounds like, for Universe and the similar sounds."
        case .transcripts: "The words of the databases that were transcribed."
        case .columns: "What the files say of themselves, for the columns of the list such as the scene and take."
        case .changes: "Written beside the library, and put in it a little later."
        case .free: "Left by what was removed, and used again by what is added."
        }
    }

    var color: RGBColor {
        switch self {
        case .waveforms: RGBColor(red: 0.25, green: 0.48, blue: 1)
        case .sounds: RGBColor(red: 0.98, green: 0.62, blue: 0.16)
        case .search: RGBColor(red: 0.96, green: 0.82, blue: 0.24)
        case .universe: RGBColor(red: 0.65, green: 0.4, blue: 0.96)
        case .transcripts: RGBColor(red: 0.24, green: 0.76, blue: 0.45)
        case .columns: RGBColor(red: 0.93, green: 0.36, blue: 0.5)
        case .changes: RGBColor(red: 0.3, green: 0.75, blue: 0.85)
        case .free: RGBColor(red: 0.5, green: 0.5, blue: 0.53)
        }
    }
}
