import SwiftUI

@main
struct SoundiverApp: App {
    @State private var startup: Result<AppModel, Error>

    init() {
        _startup = State(initialValue: Self.start())
    }

    /// The library goes to the folder that was chosen for it before anything reads it.
    private static func start() -> Result<AppModel, Error> {
        Result {
            guard LibraryStore.customLocation == nil else { return try AppModel() }
            let location = LibraryLocation(), problem = location.finishMove()
            try location.check()
            let model = try AppModel()
            model.libraryError = problem
            return model
        }
    }

    var body: some Scene {
        Window("Soundiver", id: "main") {
            switch startup {
            case .success(let model):
                ContentView(model: model)
                    .frame(minWidth: ContentView.minWidth, minHeight: 540)
            case .failure(let error):
                LibraryProblemView(error: error) { startup = Self.start() }
                    .frame(minWidth: 500, minHeight: 300)
            }
        }
        .defaultSize(width: 1280, height: 800)
        .windowStyle(.hiddenTitleBar)
        .commands {
            AboutCommand()
            if case .success(let model) = startup { AppCommands(model: model) }
        }
        // Its scene gives the Window menu its item.
        Window("Sampler", id: "sampler") {
            if case .success(let model) = startup { SamplerView(model: model) }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1220, height: 864)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
        Window("About Soundiver", id: "about") {
            AboutWindowView()
                .tint(accentColor)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 720, height: 452)
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)
        Settings {
            if case .success(let model) = startup { SettingsView(model: model) }
        }
    }

    private var accentColor: Color? {
        if case .success(let model) = startup { model.effectiveAccentColor.color } else { nil }
    }
}

/// "About Soundiver" in the app menu opens `AboutWindowView`, in place of the standard panel.
private struct AboutCommand: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Soundiver") { openWindow(id: "about") }
        }
    }
}
