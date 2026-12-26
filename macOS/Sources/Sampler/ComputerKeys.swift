import Carbon.HIToolbox

/// The computer's keys that play the sampler, laid out like a piano's: the middle row is the white keys, the row over it the black ones.
/// By where they are on the keyboard, whatever they type: A W S E D… in QWERTY is Q Z S E D… in AZERTY.
enum ComputerKeys {
    /// Semitones over the C they start from.
    static let notes: [UInt16: Int] = [
        kVK_ANSI_A: 0, kVK_ANSI_W: 1, kVK_ANSI_S: 2, kVK_ANSI_E: 3, kVK_ANSI_D: 4, kVK_ANSI_F: 5, kVK_ANSI_T: 6, kVK_ANSI_G: 7, kVK_ANSI_Y: 8,
        kVK_ANSI_H: 9, kVK_ANSI_U: 10, kVK_ANSI_J: 11, kVK_ANSI_K: 12, kVK_ANSI_O: 13, kVK_ANSI_L: 14, kVK_ANSI_P: 15, kVK_ANSI_Semicolon: 16,
    ].reduce(into: [:]) { $0[UInt16($1.key)] = $1.value }

    /// An octave down, an octave up.
    static let octaveSteps = [UInt16(kVK_ANSI_Z): -1, UInt16(kVK_ANSI_X): 1]

    /// What each of `notes` types in the keyboard layout in use, by semitone.
    @MainActor static func labels() -> [Int: String] {
        notes.reduce(into: [:]) { $0[$1.value] = label(of: $1.key) }
    }
}
