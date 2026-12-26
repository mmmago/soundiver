import AppKit
import SwiftUI

/// A key with its modifiers, for a `KeyAction`. Recorded, it's matched on the physical key, so it doesn't depend on the keyboard layout any more.
struct KeyShortcut: Codable, Equatable {
    static let modifierMask: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    /// nil for the letters of the standard shortcuts: matched on what they type, wherever the keyboard's layout has them (⌘A in AZERTY).
    let keyCode: UInt16?
    /// The raw value of `NSEvent.ModifierFlags`, only those of `modifierMask`.
    let modifiers: UInt
    /// What the key showed when it was recorded, see `name(of:)`.
    let key: String

    init(keyCode: UInt16?, modifiers: NSEvent.ModifierFlags = [], key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection(Self.modifierMask).rawValue
        self.key = key
    }

    init?(event: NSEvent) {
        guard event.type == .keyDown, let key = Self.name(of: event) else { return nil }
        self.init(keyCode: event.keyCode, modifiers: event.modifierFlags, key: key)
    }

    static func letter(_ letter: String, _ modifiers: NSEvent.ModifierFlags = []) -> KeyShortcut {
        KeyShortcut(keyCode: nil, modifiers: modifiers, key: letter)
    }

    /// One of the keys that have a name here: "Space", "←", "F5"…
    static func named(_ name: String, _ modifiers: NSEvent.ModifierFlags = []) -> KeyShortcut {
        KeyShortcut(keyCode: namedKeys.first { $0.value == name }?.key, modifiers: modifiers, key: name)
    }

    var modifierFlags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    /// As in the menus: "⌃⌥⇧⌘S".
    var title: String {
        let flags = modifierFlags
        let symbols: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return symbols.filter { flags.contains($0.0) }.map(\.1).joined() + key
    }

    // MARK: - Matching

    func matches(_ event: NSEvent) -> Bool {
        isKey(of: event) && event.modifierFlags.intersection(Self.modifierMask) == modifierFlags
    }

    /// Once no shortcut matches exactly: the keypad's Enter is also Return, forward delete also Delete, and a key without modifiers
    /// also works with Shift if `ignoringShift`.
    func looselyMatches(_ event: NSEvent, ignoringShift: Bool) -> Bool {
        var flags = event.modifierFlags.intersection(Self.modifierMask)
        if ignoringShift, modifiers == 0 { flags.remove(.shift) }
        return flags == modifierFlags && (isKey(of: event) || keyCode != nil && Self.companions[event.keyCode] == keyCode)
    }

    /// Whatever the modifiers: for a key going up.
    func isKey(of event: NSEvent) -> Bool {
        if let keyCode { event.keyCode == keyCode } else { event.charactersIgnoringModifiers?.uppercased() == key }
    }

    /// The same keys for the user, recorded or not.
    func isSame(as other: KeyShortcut) -> Bool {
        modifiers == other.modifiers && (key == other.key || keyCode != nil && keyCode == other.keyCode)
    }

    private static let companions: [UInt16: UInt16] = [76: 36, 117: 51]

    // MARK: - What the key does elsewhere

    /// An arrow alone: it also moves in the universe, the sidebar and the text fields.
    var isPlainArrow: Bool { modifiers == 0 && keyCode.map { (123...126).contains($0) } == true }

    /// Whether it types nothing and moves nothing in a text field: it has ⌘ or ⌃, or it's a function key.
    var isSafeWhileTyping: Bool {
        !modifierFlags.isDisjoint(with: [.command, .control]) || keyCode.map { Self.functionKeys[$0] != nil } == true
    }

    /// Why no action can have it, or nil: these keys move in the list of sounds and between the fields.
    var reservation: String? {
        guard modifierFlags.isDisjoint(with: [.command, .option, .control]), let keyCode else { return nil }
        switch key {
        case "↑", "↓": return modifiers == 0 ? "\(key) moves in the list of sounds." : nil
        case "⇥": return "\(title) moves from one field to the next."
        default: return Self.scrollingKeys[keyCode] == nil ? nil : "\(key) moves in the list of sounds."
        }
    }

    // MARK: - Menus

    /// For a menu item, or nil when it can't be one: as a menu shortcut, a key without ⌘ or ⌃ would also work while typing,
    /// and menus don't tell the keypad from the other keys.
    var menuShortcut: KeyboardShortcut? {
        guard isSafeWhileTyping, let character = Self.menuCharacters[key] ?? (key.count == 1 ? key.lowercased().first : nil) else { return nil }
        var flags: EventModifiers = []
        for (flag, modifier) in [(.command, .command), (.option, .option), (.control, .control), (.shift, .shift)] as [(NSEvent.ModifierFlags, EventModifiers)]
        where modifierFlags.contains(flag) { flags.insert(modifier) }
        return KeyboardShortcut(KeyEquivalent(character), modifiers: flags, localization: .custom)
    }

    /// The menu item that has this shortcut, whose title isn't one of `ignoring`.
    func item(in menu: NSMenu, ignoring: Set<String>) -> NSMenuItem? {
        for item in menu.items {
            if let submenu = item.submenu, let found = self.item(in: submenu, ignoring: ignoring) { return found }
            // With the 🌐 key, those of the Window menu: not the same shortcut.
            guard !item.keyEquivalent.isEmpty, !item.isHidden || item.allowsKeyEquivalentWhenHidden, !item.keyEquivalentModifierMask.contains(.function), !ignoring.contains(item.title) else { continue }
            var flags = item.keyEquivalentModifierMask.intersection(Self.modifierMask)
            // A capital letter as key equivalent means Shift.
            if item.keyEquivalent != item.keyEquivalent.lowercased() { flags.insert(.shift) }
            let name = Self.menuCharacters.first { String($0.value) == item.keyEquivalent }?.key ?? item.keyEquivalent.uppercased()
            if name == key, flags == modifierFlags { return item }
        }
        return nil
    }

    private static let menuCharacters: [String: Character] = {
        var characters: [String: Character] = [
            "↑": "\u{F700}", "↓": "\u{F701}", "←": "\u{F702}", "→": "\u{F703}", "Space": " ", "Esc": "\u{1B}", "⇥": "\t", "↩": "\r", "⌤": "\u{3}",
            "⌫": "\u{8}", "⌦": "\u{7F}", "↖": "\u{F729}", "↘": "\u{F72B}", "⇞": "\u{F72C}", "⇟": "\u{F72D}",
        ]
        for number in 1...20 { characters["F\(number)"] = Character(UnicodeScalar(UInt32(0xF703 + number))!) }
        return characters
    }()

    // MARK: - Names

    private static let scrollingKeys: [UInt16: String] = [115: "↖", 119: "↘", 116: "⇞", 121: "⇟"]

    private static let functionKeys: [UInt16: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
        103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]

    private static let namedKeys: [UInt16: String] = [
        123: "←", 124: "→", 125: "↓", 126: "↑", 48: "⇥", 36: "↩", 51: "⌫", 117: "⌦", 49: "Space", 53: "Esc", 76: "⌤",
    ].merging(scrollingKeys) { $1 }.merging(functionKeys) { $1 }

    /// The key as the user sees it: the letter in capitals, the symbol of a special key, or nil for a modifier alone.
    private static func name(of event: NSEvent) -> String? {
        if let name = namedKeys[event.keyCode] { return name }
        // Without any modifier, Shift included: ⇧1 is shown "⇧1", not "⇧!".
        guard let characters = event.characters(byApplyingModifiers: []) ?? event.charactersIgnoringModifiers, !characters.isEmpty,
              // Control characters, and the private codes AppKit gives the function keys it has no name for here.
              characters.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.union(.whitespaces).contains($0) && $0.value < 0xF700 }) else { return nil }
        return characters.uppercased() + (event.modifierFlags.contains(.numericPad) ? " (keypad)" : "")
    }
}
