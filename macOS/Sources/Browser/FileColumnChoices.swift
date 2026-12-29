import AppKit

/// Which columns the file list shows, in their order, and the user's own sets of them. Saved in `UserDefaults`.
struct FileColumnChoices: Equatable, Sendable {
    private(set) var shown: [FileColumn]
    /// In the order they were saved.
    private(set) var presets: [FileColumnPreset]

    init(shown: [FileColumn] = FileColumn.standard, presets: [FileColumnPreset] = []) {
        self.shown = Self.valid(shown)
        self.presets = presets.filter { preset in !FileColumnPreset.builtIn.contains { $0.name == preset.name } }
    }

    /// Each once, the marks on the left, and always the names: sounds are renamed there.
    private static func valid(_ columns: [FileColumn]) -> [FileColumn] {
        var seen = Set<FileColumn>()
        var columns = columns.filter { seen.insert($0).inserted }
        if !seen.contains(.name) { columns.insert(.name, at: 0) }
        if seen.contains(.mark) { columns = [.mark] + columns.filter { $0 != .mark } }
        return columns
    }

    func isShown(_ column: FileColumn) -> Bool { shown.contains(column) }

    /// A new one comes last, or before the description when it's last: it takes the room that is left.
    mutating func set(_ column: FileColumn, shown isShown: Bool) {
        guard isShown != self.isShown(column) else { return }
        if isShown {
            shown.insert(column, at: shown.last == .description ? shown.count - 1 : shown.count)
        } else {
            shown.removeAll { $0 == column }
        }
        shown = Self.valid(shown)
    }

    /// Dragged in the header.
    mutating func reorder(_ columns: [FileColumn]) { shown = Self.valid(columns) }

    // MARK: Presets

    var allPresets: [FileColumnPreset] { FileColumnPreset.builtIn + presets }

    func isShown(_ preset: FileColumnPreset) -> Bool { Self.valid(preset.columns) == shown }

    mutating func show(_ preset: FileColumnPreset) { shown = Self.valid(preset.columns) }

    static func canSave(as name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespaces)
        return !name.isEmpty && !FileColumnPreset.builtIn.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// The columns shown, in place of the user's preset of that name when there is one.
    mutating func savePreset(as name: String) {
        guard Self.canSave(as: name) else { return }
        let preset = FileColumnPreset(name: name.trimmingCharacters(in: .whitespaces), columns: shown)
        if let index = presets.firstIndex(where: { $0.name.caseInsensitiveCompare(preset.name) == .orderedSame }) { presets[index] = preset } else { presets.append(preset) }
    }

    mutating func removePreset(_ preset: FileColumnPreset) { presets.removeAll { $0.name == preset.name } }

    // MARK: Saved

    private static let shownKey = "fileColumns", presetsKey = "fileColumnPresets", widthsKey = "fileColumnWidths"

    /// A column that this version doesn't know is left out.
    @MainActor static func load(from defaults: UserDefaults = .standard) -> FileColumnChoices {
        if defaults.stringArray(forKey: shownKey) == nil { adoptFormerLayout(defaults) }
        let shown = defaults.stringArray(forKey: shownKey)?.compactMap(FileColumn.init) ?? FileColumn.standard
        let presets = (defaults.array(forKey: presetsKey) as? [[String: Any]] ?? []).compactMap { saved -> FileColumnPreset? in
            guard let name = saved["name"] as? String, let columns = saved["columns"] as? [String] else { return nil }
            return FileColumnPreset(name: name, columns: columns.compactMap(FileColumn.init))
        }
        return FileColumnChoices(shown: shown, presets: presets)
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(shown.map(\.rawValue), forKey: Self.shownKey)
        defaults.set(presets.map { ["name": $0.name, "columns": $0.columns.map(\.rawValue)] as [String: Any] }, forKey: Self.presetsKey)
    }

    /// As wide as the user last made it, in every preset.
    static func width(of column: FileColumn, in defaults: UserDefaults = .standard) -> CGFloat {
        let saved = (defaults.dictionary(forKey: widthsKey) as? [String: Double])?[column.rawValue]
        return CGFloat(saved ?? Double(column.width.ideal)).clamped(column.width.min, column.width.max)
    }

    static func saveWidth(_ width: CGFloat, of column: FileColumn, in defaults: UserDefaults = .standard) {
        var widths = defaults.dictionary(forKey: widthsKey) as? [String: Double] ?? [:]
        widths[column.rawValue] = Double(width)
        defaults.set(widths, forKey: widthsKey)
    }

    // MARK: Before they could be chosen

    /// Until 1.0, AppKit kept the order and the widths of the seven columns, and the sort, under this name.
    @MainActor private static func adoptFormerLayout(_ defaults: UserDefaults) {
        guard defaults === UserDefaults.standard, let former = autosaved(as: "FileList") else { return }
        FileColumnChoices(shown: former.columns.map(\.column)).save(to: defaults)
        // The last one only took the room that was left.
        for (column, width) in former.columns.dropLast() { saveWidth(width, of: column, in: defaults) }
        if let sort = former.sort, defaults.object(forKey: "fileSort") == nil {
            defaults.set(sort.rawValue, forKey: "fileSort")
            defaults.set(!former.ascending, forKey: "fileSortDescending")
        }
    }

    /// Read by a table that nobody sees. Its autosave is never turned off: AppKit would delete what it has saved.
    @MainActor static func autosaved(as name: String) -> (columns: [(column: FileColumn, width: CGFloat)], sort: FileSort?, ascending: Bool)? {
        guard UserDefaults.standard.object(forKey: "NSTableView Columns v3 \(name)") != nil else { return nil }
        let table = NSTableView()
        for column in FileColumn.standard {
            let tableColumn = NSTableColumn(identifier: .init(column.rawValue))
            tableColumn.width = column.width.ideal
            tableColumn.minWidth = column.width.min
            tableColumn.maxWidth = column.width.max
            // Without them, AppKit doesn't give the sort back.
            if let sort = column.sort { tableColumn.sortDescriptorPrototype = NSSortDescriptor(key: sort.rawValue, ascending: column.sortsAscending) }
            table.addTableColumn(tableColumn)
        }
        table.autosaveName = name
        table.autosaveTableColumns = true
        let sort = table.sortDescriptors.first
        return (table.tableColumns.compactMap { column in FileColumn(rawValue: column.identifier.rawValue).map { ($0, column.width) } },
                sort?.key.flatMap(FileSort.init), sort?.ascending ?? true)
    }
}
