import Foundation

/// What the columns of the file list show that only the files say (`FileColumn.isInFile`): read once from each file with `SoundDetails`, then kept in the library.
enum FileDetails {
    /// Raised when what is read changes: every file is read again.
    static let version: Int64 = 1

    static let fields = Set(FileColumn.allCases.filter(\.isInFile).compactMap(\.field))

    static func read(_ file: SoundFile) -> [MetadataField: String] {
        var values = SoundDetails.values(of: file.url, name: file.name, sampleRate: file.sampleRate, duration: file.duration).filter { fields.contains($0.key) }
        // In seconds, to be sorted, and shown in the user's language.
        let created = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.creationDate] as? Date
        values[.created] = created.map { String(Int($0.timeIntervalSince1970)) }
        return values
    }

    static func json(_ values: [MetadataField: String]) -> String {
        let named = Dictionary(uniqueKeysWithValues: values.map { ($0.key.rawValue, $0.value) })
        return (try? JSONEncoder().encode(named)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    /// Without those that this version doesn't know.
    static func values(json: String) -> [MetadataField: String] {
        let named = (try? JSONDecoder().decode([String: String].self, from: Data(json.utf8))) ?? [:]
        return Dictionary(uniqueKeysWithValues: named.compactMap { name, value in MetadataField(rawValue: name).map { ($0, value) } })
    }
}
