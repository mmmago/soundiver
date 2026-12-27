/// What a key of the main window does, with a shortcut that can be changed in Settings, "Keystrokes" (`KeyBindings`, `KeyCommands`).
enum KeyAction: String, CaseIterable, Identifiable {
    case previousOccurrence, nextOccurrence
    case play, playFromStart, playFromSound, tapeBackward, tapeForward, jumpBackward, jumpForward
    case soloPrevious, soloNext, soloUnderMouse
    case maximizeWaveform, minimizeWaveform, zoomIn, zoomOut, clearSelection
    case deletePoints, undoLineEdit, redoLineEdit
    case spot, sendToSampler, selectAll, search, showInFinder, addDatabase
    case newTab, closeTab

    var id: Self { self }

    var title: String {
        switch self {
        case .previousOccurrence: "Previous Occurrence"
        case .nextOccurrence: "Next Occurrence"
        case .play: "Play or Stop"
        case .playFromStart: "Play from Start"
        case .playFromSound: "Play from First Sound"
        case .tapeBackward: "Wind Backward"
        case .tapeForward: "Wind Forward"
        case .jumpBackward: "Jump Backward"
        case .jumpForward: "Jump Forward"
        case .soloPrevious: "Solo Previous Channel"
        case .soloNext: "Solo Next Channel"
        case .soloUnderMouse: "Solo Channel Under the Mouse"
        case .maximizeWaveform: "Maximize Waveform"
        case .minimizeWaveform: "Minimize Waveform"
        case .zoomIn: "Zoom In"
        case .zoomOut: "Zoom Out"
        case .clearSelection: "Clear Selection"
        case .deletePoints: "Delete Points in Selection"
        case .undoLineEdit: "Undo Sound Change"
        case .redoLineEdit: "Redo Sound Change"
        case .spot: "Spot"
        case .sendToSampler: "Send to Sampler"
        case .selectAll: "Select All Sounds"
        case .search: "Search"
        case .showInFinder: "Show in Finder"
        case .addDatabase: "Add Database…"
        case .newTab: "New Tab"
        case .closeTab: "Close Tab"
        }
    }

    var explanation: String {
        switch self {
        case .previousOccurrence: "Goes to the place before where the text of “Search transcript” is said."
        case .nextOccurrence: "Goes to the next place where it's said."
        case .play: "From the playhead. Also in the windows of the effects."
        case .playFromStart: "From the start of the sound, or of the selected portions."
        case .playFromSound: "Past the silence at the start of the sound. With selected portions, from the first one."
        case .tapeBackward: "While held, winds the sound backward like a tape, faster and faster."
        case .tapeForward: "While held, winds the sound forward like a tape, faster and faster."
        case .jumpBackward: "Moves the playhead back by the jump length, also while playing."
        case .jumpForward: "Moves the playhead on by the jump length, also while playing."
        case .soloPrevious: "Solos the channel above, one at a time, then none."
        case .soloNext: "Solos the channel below, one at a time, then none."
        case .soloUnderMouse: "In the waveform, alone; again to hear them all."
        case .maximizeWaveform: "Gives the waveform panel its greatest height."
        case .minimizeWaveform: "Gives the waveform panel its smallest height."
        case .zoomIn: "In the waveform."
        case .zoomOut: "In the waveform."
        case .clearSelection: "Clears the selected portions of the waveform."
        case .deletePoints: "The clip gain and pitch points in the selected portions."
        case .undoLineEdit: "The last change of the gain, pitch, speed, pan, width, volume, clip gain or pitch line. In the sampler, of anything but its effects."
        case .redoLineEdit: "The last change that was undone."
        case .spot: "Sends the selected sounds, or the selected portions, to the DAW."
        case .sendToSampler: "The selected sounds, or the selected portions, as they are heard, each in the first free track of the sampler."
        case .selectAll: "Every sound of the list."
        case .search: "Goes to the search field."
        case .showInFinder: "The files of the selected sounds."
        case .addDatabase: "A folder or a disk of sounds."
        case .newTab: "Another search of the file list, with its own sounds selected, named after what is searched in it."
        case .closeTab: "The tab in front, with the ones selected along with it, while there are several. Otherwise the window."
        }
    }

    var standard: KeyShortcut {
        switch self {
        case .previousOccurrence: .named("←", .control)
        case .nextOccurrence: .named("→", .control)
        case .play: .named("Space")
        case .playFromStart: .named("↩")
        case .playFromSound: .named("Space", .shift)
        case .tapeBackward: .named("←")
        case .tapeForward: .named("→")
        case .jumpBackward: .named("←", .shift)
        case .jumpForward: .named("→", .shift)
        case .soloPrevious: .named("↑", .shift)
        case .soloNext: .named("↓", .shift)
        case .soloUnderMouse: .letter("S", .shift)
        case .maximizeWaveform: .named("↑", .control)
        case .minimizeWaveform: .named("↓", .control)
        case .zoomIn: .letter("T")
        case .zoomOut: .letter("R")
        case .clearSelection: .named("Esc")
        case .deletePoints: .named("⌫")
        case .undoLineEdit: .letter("Z", .command)
        case .redoLineEdit: .letter("Z", [.shift, .command])
        case .spot: .letter("S")
        case .sendToSampler: .letter("S", .control)
        case .selectAll: .letter("A", .command)
        case .search: .letter("F", .command)
        case .showInFinder: .letter("R", .command)
        case .addDatabase: .letter("N", .command)
        case .newTab: .letter("T", .command)
        case .closeTab: .letter("W", .command)
        }
    }

    var isOccurrence: Bool { self == .previousOccurrence || self == .nextOccurrence }

    /// Those that also work while a text is typed, with a key that types nothing.
    var worksWhileTyping: Bool {
        switch self {
        case .maximizeWaveform, .minimizeWaveform, .search, .showInFinder, .addDatabase, .newTab, .closeTab: true
        default: false
        }
    }

    /// Those whose key, without modifiers, also works with Shift, unless something else has that shortcut.
    var ignoresShift: Bool {
        switch self {
        case .play, .playFromStart, .zoomIn, .zoomOut, .clearSelection, .deletePoints: true
        default: false
        }
    }

    /// Those that are only done once while the key is held.
    var isDoneOnce: Bool {
        switch self {
        case .play, .playFromSound, .soloPrevious, .soloNext, .soloUnderMouse, .maximizeWaveform, .minimizeWaveform, .spot, .sendToSampler, .search, .showInFinder, .addDatabase, .newTab, .closeTab: true
        default: false
        }
    }
}
