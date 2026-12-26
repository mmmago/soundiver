import SwiftUI

/// The menu item of a `KeyAction`. Its shortcut is the menu's own if `isNative`, and if a menu can have it; otherwise it's only shown, in brackets,
/// and `KeyCommands` does it: as a menu shortcut, it would also work while typing.
struct KeyActionButton: View {
    let keyAction: KeyAction
    var title: String?
    var isNative = false
    let keys: KeyBindings
    let perform: () -> Void

    private var menuShortcut: KeyboardShortcut? { isNative ? keys[keyAction]?.menuShortcut : nil }

    var body: some View {
        let title = title ?? keyAction.title
        Button(menuShortcut == nil ? keys.hint(title, keyAction) : title, action: perform)
            .keyboardShortcut(menuShortcut)
    }
}
