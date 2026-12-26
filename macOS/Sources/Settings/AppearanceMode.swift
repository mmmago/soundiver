import AppKit

/// The app's look, whatever macOS uses, or the same as macOS.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case dark, light, system

    var id: Self { self }

    var title: String {
        switch self {
        case .dark: "Dark"
        case .light: "Light"
        case .system: "System"
        }
    }

    /// For `NSApp.appearance`: every window of the app, plugins and settings included. nil follows macOS.
    var appearance: NSAppearance? {
        switch self {
        case .dark: NSAppearance(named: .darkAqua)
        case .light: NSAppearance(named: .aqua)
        case .system: nil
        }
    }
}
