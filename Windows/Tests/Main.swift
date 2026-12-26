import SoundiverKit
import Testing

/// Runs the tests in the loop of an app without a window: those of the interface open theirs.
@main struct Main {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        Task.detached { await Testing.__swiftPMEntryPoint() as Never }
        MainActor.assumeIsolated { NSApp.run() }
    }
}
