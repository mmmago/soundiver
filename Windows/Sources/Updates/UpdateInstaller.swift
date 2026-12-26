import Foundation
import SoundiverKit
import SDPlatform

/// Puts a downloaded version in place of this one, then opens it: its installer does both.
enum UpdateInstaller {
    /// How the name of its file ends on GitHub, as Tools\package.ps1 writes it. An app for x64 stays one on an ARM PC.
    #if arch(arm64)
    static let suffix = "-Windows-arm64.exe"
    #else
    static let suffix = "-Windows-x64.exe"
    #endif
    static let note: String? = nil

    /// Windows doesn't replace a plug-in that a DAW has open, and the installer would stop half way.
    static var problem: String? {
        let bundles = VST3Scanner.folders.flatMap { folder in ["Sampler", "Host"].map { folder.appending(path: "Soundiver \($0).vst3/Contents") } }
        let programs = bundles.flatMap { contents in ["arm64-win", "x86_64-win"].map { contents.appending(path: $0).appending(path: contents.deletingLastPathComponent().lastPathComponent) } }
        return programs.contains { $0.filePath.withWide { sd_is_in_use($0) } } ? "Your DAW has Soundiver's plug-ins open. Close it, then try again." : nil
    }

    /// It goes where the former one is, with what was chosen then, and waits for this one to be closed.
    static func install(_ file: URL, _ update: AppUpdate) async throws {
        let isStarted = file.shownPath.withWide { path in "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /RELAUNCH=1".withWide { sd_start(path, $0) } }
        if !isStarted { throw ParakeetError(errorDescription: "The installer can't be opened.") }
    }
}
