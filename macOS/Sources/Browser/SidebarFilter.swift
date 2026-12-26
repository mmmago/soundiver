import Foundation

/// The text of `SidebarFilterField`: a name matches when it contains it, whatever the case and accents.
struct SidebarFilter: Equatable {
    var text = ""

    var isActive: Bool { !query.isEmpty }

    func matches(_ name: String) -> Bool {
        !isActive || name.localizedStandardContains(query)
    }

    /// The manufacturers whose name matches keep all their libraries; the others keep the ones that match, or go.
    func filter(_ manufacturers: [LibraryNode]) -> [LibraryNode] {
        guard isActive else { return manufacturers }
        return manufacturers.compactMap { manufacturer in
            if matches(manufacturer.name) { return manufacturer }
            var narrowed = manufacturer
            narrowed.children = manufacturer.children.filter { matches($0.name) }
            return narrowed.children.isEmpty ? nil : narrowed
        }
    }

    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}
