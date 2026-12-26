import SwiftUI

extension View {
    /// A panel over the universe: while the mouse is on it, the dots under it aren't hovered and their names don't show.
    func covering(_ name: String, _ commands: UniverseCommands) -> some View {
        onHover { commands.setCovered(name, $0) }
            .onDisappear { commands.setCovered(name, false) }
    }
}
