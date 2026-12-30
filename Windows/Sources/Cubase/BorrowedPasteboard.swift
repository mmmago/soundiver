import Foundation
import SDPlatform
import SoundiverKit

/// The clipboard, used for a moment to hand a file over, then given back as it was, unless something else was copied meanwhile.
@MainActor
final class BorrowedPasteboard {
    /// nil once it was given back.
    private var former: OpaquePointer?
    private var number: UInt32

    init() {
        former = sd_clipboard_keep()
        number = sd_clipboard_number()
    }

    isolated deinit { sd_clipboard_release(former) }

    func put(_ file: URL) {
        let now = file.shownPath.withWide { sd_clipboard_put_file($0) }
        if now != 0 { number = now }
    }

    func giveBack() {
        guard let former, sd_clipboard_number() == number else { return }
        _ = sd_clipboard_put_back(former)
        sd_clipboard_release(former)
        self.former = nil
    }
}
