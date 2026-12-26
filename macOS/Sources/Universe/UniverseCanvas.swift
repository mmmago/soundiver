import SwiftUI

/// The AppKit view that draws the universe, in SwiftUI.
struct UniverseCanvas: NSViewRepresentable {
    let model: AppModel
    let universe: UniverseModel
    /// Only the sounds in the list are lit: those of the folder, the category or the search.
    let emphasized: Set<Int64>?
    let background: Color

    func makeNSView(context: Context) -> UniverseNSView {
        let view = UniverseNSView()
        view.onSelect = { [weak model] id in model?.selectFromUniverse(id) }
        view.describe = { [weak model] id in model?.universeLabel(for: id) }
        universe.commands.view = view
        model.window.universe = view
        // The keys go to the universe, not to the list hidden behind it.
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return view
    }

    func updateNSView(_ view: UniverseNSView, context: Context) {
        view.background = NSColor(background)
        view.show(universe.map, emphasized: emphasized, highlightedCategory: universe.highlightedCategory,
                  selectedID: universe.selectedID, similarIDs: universe.similar.map(\.id))
    }
}
