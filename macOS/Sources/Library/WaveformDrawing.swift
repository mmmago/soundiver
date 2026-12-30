/// Which sounds get a waveform in the file list.
enum WaveformDrawing: String, CaseIterable, Sendable {
    /// All of them: they're read once, in the background, and their waveforms are kept in the library.
    case automatic
    /// Only those that are selected, until the app is closed. The waveforms already in the library are shown.
    case selected

    var title: String {
        switch self {
        case .automatic: "All the sounds"
        case .selected: "Only the selected sounds"
        }
    }
}
