import Foundation

/// The text of each line of the "Metadata" pane for a sound: what the library knows at once, then what its file says (`SoundDetails`).
/// nil: the sound has nothing for it, and the line isn't shown.
struct MetadataText {
    let file: SoundFile
    let details: SoundDetails
    /// The name of its category in Soundiver.
    let categoryName: String?
    let database: SoundDatabase?

    func value(_ field: MetadataField) -> String? {
        let text: String? = switch field {
        case .artwork: nil
        case .name: file.name
        case .description: file.description
        case .category: categoryName
        case .manufacturer: folders.first
        case .library: folders.count >= 2 ? folders[1] : file.library.isEmpty ? details.values[.library] : file.library
        case .sampleRate: file.sampleRate > 0 ? FileColumn.sampleRate.text(for: file) : nil
        case .bitDepth: bitDepth
        case .channels: details.values[.channels] ?? (file.channels > 0 ? String(file.channels) : nil)
        case .duration: file.duration > 0 ? TimeText.string(file.duration, decimals: 3) : nil
        case .peak: file.thumbnail.map { $0.peak > 0 ? String(format: "%.1f dBFS", 20 * log10(Double($0.peak))) : "Silent" }
        case .marked: file.isMarked ? "Yes" : "No"
        case .database: database?.name
        case .folder: folder
        case .path: file.path
        default: details.values[field]
        }
        guard let text, !text.isEmpty else { return nil }
        return text
    }

    private var bitDepth: String? {
        guard file.bitDepth > 0 else { return nil }
        let isFloat = details.values[.encoding]?.contains("floating point") == true
        return isFloat ? "\(file.bitDepth)-bit float" : "\(file.bitDepth)-bit"
    }

    /// The folders it's in, from its database's root: its manufacturer, then its library (`LibraryNode`).
    private var folders: [String] {
        guard let root = database?.root else { return [] }
        let parent = file.url.deletingLastPathComponent().path(percentEncoded: false)
        let inside = root.hasSuffix("/") ? root : root + "/"
        guard parent.hasPrefix(inside) else { return [] }
        return parent.dropFirst(inside.count).split(separator: "/").map(String.init)
    }

    /// Where it is in its database, or the database's own folder.
    private var folder: String? {
        let parent = file.url.deletingLastPathComponent().path(percentEncoded: false)
        guard let root = database?.root, parent.hasPrefix(root) else { return parent }
        let inside = parent.dropFirst(root.count).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return inside.isEmpty ? (root as NSString).lastPathComponent : inside
    }
}
