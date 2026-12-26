import Foundation

/// What tells this app from another build of it on the same Mac. In one place for the plug-ins too: there, `Bundle.main` is the DAW.
enum AppIdentity {
    /// As `SOUNDIVER_BUNDLE_IDENTIFIER` in Config/Soundiver.xcconfig.
    static let bundleIdentifier = "io.github.mmmago.Soundiver"
    /// In Application Support: the library, and what is kept next to it (presets, pitch programs, list of the effects).
    static let supportFolder = URL.applicationSupportDirectory.appending(path: bundleIdentifier, directoryHint: .isDirectory)
    /// Emptied by the app as it goes.
    static let temporaryFolder = URL.temporaryDirectory.appending(path: bundleIdentifier, directoryHint: .isDirectory)
    /// The shared memory of `SamplerLink` (31 characters at most). Change its number with what is in it.
    static let samplerLink = "/Soundiver.sampler.1"
}
