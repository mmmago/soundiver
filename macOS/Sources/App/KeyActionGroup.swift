/// The sections of Settings, "Keystrokes".
enum KeyActionGroup: String, CaseIterable, Identifiable {
    case playback = "Playback"
    case channels = "Channels"
    case transcript = "Transcript"
    case waveform = "Waveform"
    case lines = "Clip Gain and Pitch Lines"
    case sounds = "Sounds"
    case tabs = "Tabs"

    var id: Self { self }

    var actions: [KeyAction] {
        switch self {
        case .playback: [.play, .playFromStart, .playFromSound, .tapeBackward, .tapeForward, .jumpBackward, .jumpForward]
        case .channels: [.soloPrevious, .soloNext, .soloUnderMouse]
        case .transcript: [.previousOccurrence, .nextOccurrence]
        case .waveform: [.maximizeWaveform, .minimizeWaveform, .zoomIn, .zoomOut, .clearSelection]
        case .lines: [.deletePoints, .undoLineEdit, .redoLineEdit]
        case .sounds: [.spot, .sendToSampler, .selectAll, .search, .showInFinder, .addDatabase]
        case .tabs: [.newTab, .closeTab]
        }
    }
}
