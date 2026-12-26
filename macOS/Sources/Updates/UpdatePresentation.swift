import SwiftUI

/// What the main window shows of the updates: the sheet of a newer version, and the About window, with what is new, the first time that a version is opened.
struct UpdatePresentation: ViewModifier {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content
            .task {
                if model.isAtHome && Self.isNewHere() {
                    // Once the main window is there: it would open over it.
                    try? await Task.sleep(for: .milliseconds(500))
                    openWindow(id: "about")
                }
            }
            .task { if AppUpdate.isOffered && model.isAtHome || AppUpdate.ownFeed != nil { await model.updater.watch() } }
            // Only its buttons close it.
            .sheet(item: Binding { model.updater.update } set: { _ in }) { update in
                UpdateSheet(model: model, updater: model.updater, update: update)
            }
            .alert("Updates", isPresented: Binding { model.updater.answer != nil } set: { if !$0 { model.updater.answer = nil } }, presenting: model.updater.answer) { _ in
            } message: { answer in
                Text(answer)
            }
    }

    /// Once for each version: the first one ever opened on this computer, then each update.
    static func isNewHere(_ version: String = AboutWindowView.currentVersion, in defaults: UserDefaults = .standard) -> Bool {
        defer { defaults.set(version, forKey: "releaseNotesShown") }
        return defaults.string(forKey: "releaseNotesShown") != version
    }
}
