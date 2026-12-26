import SwiftUI

/// The two buttons of the About window. macOS takes the tint of its own prominent buttons away when the window isn't in front:
/// a black label couldn't be read any more in dark mode.
struct AboutButtonStyle: ButtonStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 24).padding(.vertical, 12)
            .background(color, in: .rect(cornerRadius: 6))
            .overlay { if configuration.isPressed { RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.15)) } }
            .contentShape(.rect(cornerRadius: 6))
    }
}
