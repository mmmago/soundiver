import SwiftUI

/// What a pop-up menu shows: the chosen value in the primary color (white in dark mode) and the up and down chevrons,
/// on a gray rounded background. macOS draws the value of its own pop-up buttons in gray.
struct MenuPickerLabel: View {
    let title: String
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 10, weight: .bold))
        }
        .foregroundStyle(.primary)
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .frame(height: 24)
        .background(.quaternary, in: .rect(cornerRadius: 6))
        .contentShape(.rect(cornerRadius: 6))
        .opacity(isEnabled ? 1 : 0.4)
    }
}
