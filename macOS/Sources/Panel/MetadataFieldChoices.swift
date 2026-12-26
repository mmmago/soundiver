import SwiftUI

/// Which lines the "Metadata" pane shows, and in which order. Saved in `UserDefaults`.
struct MetadataFieldChoices: Equatable, Sendable {
    private(set) var order: [MetadataField]
    private(set) var shown: Set<MetadataField>

    init(order: [MetadataField] = MetadataField.allCases, shown: Set<MetadataField> = Set(MetadataField.allCases.filter(\.isShownByDefault))) {
        // Each one once, and a field added in a later version at the end.
        var seen = Set<MetadataField>()
        self.order = (order + MetadataField.allCases).filter { seen.insert($0).inserted }
        self.shown = shown
    }

    /// Those shown, in order.
    var shownFields: [MetadataField] { order.filter(shown.contains) }

    func isShown(_ field: MetadataField) -> Bool { shown.contains(field) }

    mutating func set(_ field: MetadataField, shown isShown: Bool) {
        if isShown { shown.insert(field) } else { shown.remove(field) }
    }

    mutating func move(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        order.move(fromOffsets: offsets, toOffset: destination)
    }

    // MARK: Saved

    private static let orderKey = "metadataFieldOrder"
    private static let shownKey = "metadataFieldsShown"

    static func load(from defaults: UserDefaults = .standard) -> MetadataFieldChoices {
        let order = defaults.stringArray(forKey: orderKey)?.compactMap(MetadataField.init) ?? MetadataField.allCases
        let saved = defaults.dictionary(forKey: shownKey) as? [String: Bool] ?? [:]
        let shown = MetadataField.allCases.filter { saved[$0.rawValue] ?? $0.isShownByDefault }
        return MetadataFieldChoices(order: order, shown: Set(shown))
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(order.map(\.rawValue), forKey: Self.orderKey)
        defaults.set(Dictionary(uniqueKeysWithValues: MetadataField.allCases.map { ($0.rawValue, shown.contains($0)) }), forKey: Self.shownKey)
    }
}
