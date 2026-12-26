import SDPlatform
import SoundiverKit

extension ComputerKeys {
    /// Where each key is, as the keyboard says it to Windows.
    private static let scanCodes: [UInt16: Int32] = [
        kVK_ANSI_A: 0x1E, kVK_ANSI_S: 0x1F, kVK_ANSI_D: 0x20, kVK_ANSI_F: 0x21, kVK_ANSI_G: 0x22, kVK_ANSI_H: 0x23, kVK_ANSI_J: 0x24, kVK_ANSI_K: 0x25, kVK_ANSI_L: 0x26, kVK_ANSI_Semicolon: 0x27,
        kVK_ANSI_W: 0x11, kVK_ANSI_E: 0x12, kVK_ANSI_T: 0x14, kVK_ANSI_Y: 0x15, kVK_ANSI_U: 0x16, kVK_ANSI_O: 0x18, kVK_ANSI_P: 0x19, kVK_ANSI_Z: 0x2C, kVK_ANSI_X: 0x2D,
    ].reduce(into: [:]) { $0[UInt16($1.key)] = $1.value }

    /// What a key types in the keyboard layout in use.
    @MainActor static func label(of code: UInt16) -> String? {
        guard let scan = scanCodes[code] else { return nil }
        let character = sd_key_character(sd_key_for_scan(scan), scan, false)
        return character == 0 ? nil : String(utf16CodeUnits: [character], count: 1).uppercased()
    }
}
