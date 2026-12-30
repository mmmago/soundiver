import SoundiverKit
import Testing
import WinSDK

/// Runs the tests in the loop of an app without a window: those of the interface open theirs.
@main struct Main {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        Task.detached {
            await modulesAreLoaded()
            await Testing.__swiftPMEntryPoint() as Never
        }
        MainActor.assumeIsolated { NSApp.run() }
    }

    /// Swift Testing looks for the tests in every DLL there is, and crashes on one that goes away meanwhile, as Windows' do while the app starts: once it's been the same ones for half a second.
    private static func modulesAreLoaded() async {
        var modules: [HMODULE?] = [], since = ContinuousClock.now
        while since.duration(to: .now) < .milliseconds(500) {
            var found = [HMODULE?](repeating: nil, count: 1024), size: DWORD = 0
            K32EnumProcessModules(GetCurrentProcess(), &found, DWORD(found.count * MemoryLayout<HMODULE?>.stride), &size)
            found.removeLast(max(0, found.count - Int(size) / MemoryLayout<HMODULE?>.stride))
            if found != modules { (modules, since) = (found, .now) }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
}
