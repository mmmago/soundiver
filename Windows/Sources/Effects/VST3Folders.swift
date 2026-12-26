import Foundation
import SDPlatform

/// Where the VST3 bundles are.
extension VST3Scanner {
    static var folders: [URL] {
        let environment = ProcessInfo.processInfo.environment
        // An app for Intel would be given the folder of those of 32 bits.
        let shared = environment["CommonProgramW6432"] ?? environment["CommonProgramFiles"] ?? "C:\\Program Files\\Common Files"
        var folders = [URL(filePath: shared).appending(path: "VST3")]
        if let local = environment["LOCALAPPDATA"] { folders.append(URL(filePath: local).appending(path: "Programs/Common/VST3")) }
        return folders
    }

    /// Only those made for the processor that the app itself is made for: Windows can't load the others in it.
    static func isOffered(_ bundle: URL) -> Bool { bundle.shownPath.withWide { sd_vst3_is_loadable($0) } }
}
