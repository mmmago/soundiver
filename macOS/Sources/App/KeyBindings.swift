import AppKit
import Observation

/// The shortcut of each `KeyAction`: the standard one, or the user's.
@MainActor @Observable
final class KeyBindings {
    private static let key = "keyShortcuts"
    /// Where the spot shortcut was saved when it was the only one that could be chosen.
    private static let oldSpotKey = "spotShortcut"

    /// Only those that aren't the standard ones; nil inside for an action left without any.
    private var custom: [KeyAction: KeyShortcut?] = [:]
    /// nil: nothing is read nor saved, for the tests.
    @ObservationIgnored private let defaults: UserDefaults?

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        guard let defaults else { return }
        if let data = defaults.data(forKey: Self.key) {
            let saved = (try? JSONDecoder().decode([String: KeyShortcut?].self, from: data)) ?? [:]
            for (name, shortcut) in saved { KeyAction(rawValue: name).map { custom[$0] = .some(shortcut) } }
            // An action added since, whose standard shortcut the user had already given to another one.
            for case (let action, let shortcut?) in custom {
                for other in users(of: shortcut, except: action) where custom[other] == nil { custom[other] = .some(nil) }
            }
        } else if let data = defaults.data(forKey: Self.oldSpotKey), let spot = try? JSONDecoder().decode(KeyShortcut.self, from: data) {
            assign(spot, to: .spot)
        }
    }

    subscript(action: KeyAction) -> KeyShortcut? { custom[action] ?? action.standard }

    func isCustom(_ action: KeyAction) -> Bool { custom[action] != nil }
    var hasCustom: Bool { !custom.isEmpty }

    /// "Play or stop (Space)", or without brackets when it has no shortcut.
    func hint(_ text: String, _ action: KeyAction) -> String {
        self[action].map { "\(text) (\($0.title))" } ?? text
    }

    // MARK: - Changes

    /// Gives a shortcut to an action, or none. The actions it's in conflict with are left without one.
    func set(_ shortcut: KeyShortcut?, for action: KeyAction) {
        if let shortcut {
            for other in users(of: shortcut, except: action) { custom[other] = .some(nil) }
        }
        assign(shortcut, to: action)
        save()
    }

    func resetAll() {
        custom = [:]
        save()
    }

    private func assign(_ shortcut: KeyShortcut?, to action: KeyAction) {
        if let shortcut, shortcut.isSame(as: action.standard) { custom[action] = nil } else { custom[action] = .some(shortcut) }
    }

    private func save() {
        refreshMenus()
        defaults?.set(try? JSONEncoder().encode(Dictionary(uniqueKeysWithValues: custom.map { ($0.key.rawValue, $0.value) })), forKey: Self.key)
    }

    /// SwiftUI only changes the menus once they're opened: until then, the old shortcuts would still work and the new ones wouldn't.
    private func refreshMenus() {
        guard defaults != nil else { return }
        Task {
            // Not the app's own menu, without any of these.
            for menu in NSApp.mainMenu?.items.dropFirst().compactMap(\.submenu) ?? [] { menu.delegate?.menuNeedsUpdate?(menu) }
        }
    }

    // MARK: - Conflicts

    /// What keeps `action` from having this shortcut, or nil. `menu`: the app's, whose other items keep theirs.
    func conflict(of shortcut: KeyShortcut, for action: KeyAction, in menu: NSMenu?) -> KeyConflict? {
        if let reason = shortcut.reservation { return .reserved(reason) }
        // ⌘A, ⌘Z and ⇧⌘Z are also in the Edit menu, which gets them when the action doesn't take them.
        if !shortcut.isSame(as: action.standard), let item = menu.flatMap({ shortcut.item(in: $0, ignoring: Set(KeyAction.allCases.map(\.title))) }) {
            return .reserved("\(shortcut.title) is the shortcut of “\(item.title)” in the menus.")
        }
        let users = users(of: shortcut, except: action)
        return users.isEmpty ? nil : .used(by: users)
    }

    private func users(of shortcut: KeyShortcut, except action: KeyAction) -> [KeyAction] {
        KeyAction.allCases.filter { $0 != action && self[$0]?.isSame(as: shortcut) == true }
    }

    // MARK: - Events

    /// What a key pressed asks for. Exact shortcuts come before the loose ones: ⇧R zooms out like R,
    /// unless it has been given to something else.
    func actions(for event: NSEvent) -> [KeyAction] {
        let exact = KeyAction.allCases.filter { self[$0]?.matches(event) == true }
        return exact.isEmpty ? KeyAction.allCases.filter { self[$0]?.looselyMatches(event, ignoringShift: $0.ignoresShift) == true } : exact
    }
}
