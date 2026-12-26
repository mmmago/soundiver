import Foundation
import Observation
import UniformTypeIdentifiers

/// The user's presets of the sampler: a file each, named after it, in "Sampler Presets" next to the library. The file itself is what is shared.
@MainActor @Observable
final class SamplerPresets {
    /// As the Finder sorts them.
    private(set) var names: [String] = []
    /// The last one saved or loaded.
    var current: String?
    @ObservationIgnored let folder: URL

    static let fileExtension = "soundiverpreset"
    /// Said in the app's Info.plist.
    static let type = UTType(exportedAs: "mago.soundiver.sampler-preset")
    static var defaultFolder: URL { LibraryStore.defaultLocation.deletingLastPathComponent().appending(path: "Sampler Presets", directoryHint: .isDirectory) }

    init(folder: URL = SamplerPresets.defaultFolder) {
        self.folder = folder
        refresh()
    }

    /// The user may also put files there.
    func refresh() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let new = files.filter { $0.pathExtension == Self.fileExtension }.map { $0.deletingPathExtension().lastPathComponent }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        if new != names { names = new }
    }

    func url(of name: String) -> URL { folder.appending(path: name + "." + Self.fileExtension, directoryHint: .notDirectory) }

    /// The one that has this name, whatever its case.
    func existing(_ name: String) -> String? { names.first { $0.caseInsensitiveCompare(Self.fileName(name)) == .orderedSame } }

    /// As a file can be named: "/" can't be in it, and one that starts with a dot is hidden.
    static func fileName(_ name: String) -> String {
        let name = name.asFileName.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(name.drop { $0 == "." }.prefix(100))
    }

    /// In place of the one with the same name.
    func save(_ preset: SamplerPreset, as name: String) throws {
        let name = existing(name) ?? Self.fileName(name)
        guard !name.isEmpty else { throw SamplerPresetError.noName }
        let data = try preset.encoded()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: url(of: name), options: .atomic)
        current = name
        refresh()
    }

    func load(_ name: String) throws -> SamplerPreset { try SamplerPreset.decode(Data(contentsOf: url(of: name))) }

    /// To the Trash.
    func delete(_ name: String) throws {
        try FileManager.default.trashItem(at: url(of: name), resultingItemURL: nil)
        if current == name { current = nil }
        refresh()
    }

    /// Never over another one.
    func rename(_ name: String, to new: String) throws {
        let new = Self.fileName(new)
        guard !new.isEmpty else { throw SamplerPresetError.noName }
        guard new != name else { return }
        try FileManager.default.moveItem(at: url(of: name), to: url(of: new))
        if current == name { current = new }
        refresh()
    }

    /// A file that was shared, copied among the others: "Pads 2" when there's already another "Pads". Returns its name.
    func add(_ file: URL) throws -> String {
        let data = try Data(contentsOf: file)
        _ = try SamplerPreset.decode(data)
        refresh()
        let first = Self.fileName(file.deletingPathExtension().lastPathComponent)
        guard !first.isEmpty else { throw SamplerPresetError.noName }
        var name = first, number = 2
        while let other = existing(name) {
            // The same one again.
            if (try? Data(contentsOf: url(of: other))) == data { return other }
            name = "\(first) \(number)"
            number += 1
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: url(of: name), options: .atomic)
        refresh()
        return name
    }
}
