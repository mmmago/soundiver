import AppKit

/// What a panel to choose from has under one title.
struct SamplerPickGroup<Value: Hashable>: Identifiable {
    struct Item: Identifiable {
        let id: Value
        let title: String
        var help = ""
        /// In place of the title, where there is little room.
        var short: String?
        /// Too many of them to be shown: only when they're searched, or chosen.
        var isOnlyFound = false
    }

    let id: String
    let title: String
    let items: [Item]
    /// How many are on each line: several, for those that are many.
    let perLine: Int

    init(_ title: String, id: String? = nil, perLine: Int = 1, _ items: [Item]) {
        self.id = id ?? title
        self.title = title
        self.items = items
        self.perLine = perLine
    }

    /// Only those of its items. nil: there are none.
    func filter(_ isIncluded: (Item) -> Bool) -> Self? {
        let items = items.filter(isIncluded)
        return items.isEmpty ? nil : Self(title, id: id, perLine: perLine, items)
    }

    /// What there is of it before anything is searched.
    func shown(_ isChosen: (Value) -> Bool = { _ in false }) -> Self? { filter { !$0.isOnlyFound || isChosen($0.id) } }

    /// The room it takes, with all its titles whole as long as they aren't very long.
    var size: SamplerPickLayout.Size {
        func width(_ text: String, _ font: NSFont) -> CGFloat { (text as NSString).size(withAttributes: [.font: font]).width }
        let widest = items.reduce(0) { max($0, width($1.short ?? $1.title, SamplerPickLayout.font).rounded(.up) + 10) }
        return .init(lines: (items.count + perLine - 1) / perLine, width: max(widest * CGFloat(perLine), width(title, SamplerPickLayout.titleFont).rounded(.up) + 10).clamped(60, 190))
    }
}
