import SwiftUI

/// A pop-up menu to choose a value, shown with `MenuPickerLabel` (its value in white) instead of macOS's gray one.
/// `value` is the title of the chosen one: a menu can't read it from its items.
struct MenuPicker<Value: Hashable, Content: View>: View {
    let title: String
    @Binding var selection: Value
    let value: String
    @ViewBuilder let content: () -> Content

    init(_ title: String, selection: Binding<Value>, value: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        _selection = selection
        self.value = value
        self.content = content
    }

    var body: some View {
        Menu {
            Picker(title, selection: $selection, content: content)
                .pickerStyle(.inline)
                .labelsHidden()
        } label: {
            MenuPickerLabel(value)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}
