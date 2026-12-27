import SwiftUI

/// A search field of the bar above the file list, as wide as it's given (`SearchFieldSpace` for just its prompt).
struct SearchField: View {
    static let spacing = 5.0, horizontalPadding = 9.0
    /// Also that of the buttons next to it.
    static let height = 26.0

    @Binding var text: String
    let prompt: String
    var symbol = "magnifyingglass"
    let help: String
    /// Gives the keyboard back, with Return, or with Esc once it's empty.
    let leave: () -> Void
    /// Told when the keyboard comes and goes.
    var focusChanged: (Bool) -> Void = { _ in }
    /// Gets what puts the keyboard in the field.
    var register: ((@escaping () -> Void) -> Void)?
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: Self.spacing) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .focused($isFocused)
                .help(help)
                .onSubmit(leave)
                .onExitCommand { if text.isEmpty { leave() } else { clear() } }
            if !text.isEmpty {
                Button("Clear Search", systemImage: "xmark.circle.fill", action: clear)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, Self.horizontalPadding)
        .frame(height: Self.height)
        .background(.quinary, in: .capsule)
        // Empty, it has nothing to select: a drag moves the window.
        .background { WindowDragHandle(movesWindow: text.isEmpty) }
        .overlay {
            Capsule().strokeBorder(isFocused ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator), lineWidth: isFocused ? 2 : 1)
        }
        .contentShape(.capsule)
        .onAppear { register? { isFocused = true } }
        .onChange(of: isFocused) { focusChanged(isFocused) }
        .onDisappear { focusChanged(false) }
    }

    private func clear() { text = "" }
}
