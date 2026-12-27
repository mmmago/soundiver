import SwiftUI

/// Left of "Search transcript": opens a tab of the file list, named after what is searched in it.
struct NewTabButton: View {
    let model: AppModel

    var body: some View {
        Button(action: model.openTab) {
            Image(systemName: "plus.square.on.square")
                .font(.callout)
                .frame(width: SearchField.height + 6, height: SearchField.height)
                .foregroundStyle(.primary)
                .background(.quinary, in: .capsule)
                .overlay { Capsule().strokeBorder(.separator) }
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("New Tab")
        .help(model.keys.hint("New tab: another search, with its own sounds selected", .newTab))
        .fixedSize()
        .background { WindowDragHandle() }
    }
}
