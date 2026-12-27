import SwiftUI

/// Right of the search field: shows the universe of the database in place of the list, and back.
/// Lit when a sound is selected: its universe shows the sounds like it. Only its background and outline are tinted: in the
/// accent color, its label looked disabled.
struct UniverseButton: View {
    let model: AppModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isOn = model.universe.isShown
        let isLit = model.file != nil
        Button(action: model.toggleUniverse) {
            // As wide as in semibold, lit or not.
            label(.semibold)
                .hidden()
                .overlay { label(isOn || isLit ? .semibold : .regular).fixedSize() }
                .padding(.horizontal, 10)
                .frame(height: SearchField.height)
                .foregroundStyle(isOn || colorScheme == .dark ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .background(isOn ? AnyShapeStyle(.tint) : isLit ? AnyShapeStyle(.tint.opacity(0.16)) : AnyShapeStyle(.quinary), in: .capsule)
                .overlay {
                    Capsule().strokeBorder(isOn || isLit ? AnyShapeStyle(.tint.opacity(isOn ? 0 : 0.5)) : AnyShapeStyle(.separator))
                }
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .help(isOn ? "Back to the list of sounds" : "Universe: the sounds of this database, each close to those that sound alike")
        .fixedSize()
        .background { WindowDragHandle() }
    }

    private func label(_ weight: Font.Weight) -> some View {
        Label("Universe", systemImage: "fireworks").font(.callout.weight(weight))
    }
}
