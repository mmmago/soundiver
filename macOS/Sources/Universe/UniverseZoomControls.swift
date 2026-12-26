import SwiftUI

/// Bottom right of the universe, in a row so that the Similar Sounds panel above has more room: zoom in, zoom out, show it all.
struct UniverseZoomControls: View {
    let commands: UniverseCommands

    var body: some View {
        HStack(spacing: 2) {
            button("Zoom In", "plus.magnifyingglass", commands.zoomIn)
            button("Zoom Out", "minus.magnifyingglass", commands.zoomOut)
            button("Show the Whole Universe", "arrow.up.left.and.arrow.down.right", commands.fit)
        }
        .padding(4)
        .background(.regularMaterial, in: .capsule)
        .overlay(Capsule().strokeBorder(.separator))
    }

    private func button(_ title: LocalizedStringKey, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .font(.system(size: 14))
            .frame(width: 28, height: 28)
            .contentShape(.rect)
            .help(Text(title))
    }
}
