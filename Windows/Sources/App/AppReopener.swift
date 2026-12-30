import Foundation
import SoundiverKit
import SDPlatform

/// Opens the app again once this one is gone: the new one waits for it (`App.main`, in the kit).
enum AppReopener {
    static func reopen() throws {
        guard let app = Bundle.main.executableURL else { throw CocoaError(.fileNoSuchFile) }
        if !app.shownPath.withWide({ path in "-reopen \(ProcessInfo.processInfo.processIdentifier)".withWide { sd_start(path, $0) } }) { throw CocoaError(.executableNotLoadable) }
    }
}
