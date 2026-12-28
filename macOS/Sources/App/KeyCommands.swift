import SwiftUI

/// The shortcuts of `KeyBindings`, for the whole main window, most of them except while typing in a text field.
/// The tape's wind the sound while they are held, so their release is followed too.
struct KeyCommands: ViewModifier {
    let model: AppModel
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear(perform: start)
            .onDisappear(perform: stop)
            // Their release would then go elsewhere.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in model.releaseTapeKeys() }
            .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in model.releaseTapeKeys() }
    }

    private func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
            MainActor.assumeIsolated {
                guard event.type == .keyUp else { return handle(event) }
                release(event)
                return false
            } ? nil : event
        }
    }

    private func stop() {
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        model.releaseTapeKeys()
    }

    /// Whatever has the keyboard by then, and whatever the modifiers.
    private func release(_ event: NSEvent) {
        for action in [KeyAction.tapeBackward, .tapeForward] where model.keys[action]?.isKey(of: event) == true {
            model.releaseTapeKey(forward: action == .tapeForward)
        }
    }

    private func handle(_ event: NSEvent) -> Bool {
        // In a plugin's window, the key that plays still plays and stops, unless one of its text fields is being typed in.
        if let window = event.window, let effect = window.delegate as? EffectWindow, !(window.firstResponder is NSText) {
            guard model.keys[.play]?.matches(event) == true else { return false }
            if event.isARepeat { return true }
            // What goes through it: the sampler, or the sound of the main window.
            if model.sampler.owns(effect.slot) { model.sampler.togglePlayback() } else { model.togglePlayback() }
            return true
        }
        guard let window = event.window, window === model.window.fileTable?.window, window.attachedSheet == nil else { return false }
        if leavesWaveformOrSearch(event, in: window) { return true }
        return model.keys.actions(for: event).contains { isAvailable($0, in: window) && perform($0, for: event) } || takesPencil(event, in: window)
    }

    /// V with ⌘ or ⌥ held over the waveform: the key that draws the clip gain, or the pitch. Neither can be changed.
    private func takesPencil(_ event: NSEvent, in window: NSWindow) -> Bool {
        let flags = event.modifierFlags.intersection(KeyShortcut.modifierMask)
        guard flags == .command || flags == .option, event.charactersIgnoringModifiers?.lowercased() == "v", !(window.firstResponder is NSText), let waveform = model.window.waveform else { return false }
        return event.isARepeat || waveform.togglePencil(flags: flags)
    }

    /// Return leaves the transcript's search field. ↑ and ↓ go from the waveform to the list, which then gets them. Neither can be changed.
    private func leavesWaveformOrSearch(_ event: NSEvent, in window: NSWindow) -> Bool {
        guard event.modifierFlags.isDisjoint(with: KeyShortcut.modifierMask) else { return false }
        switch event.specialKey {
        case .carriageReturn?, .enter?:
            guard model.window.isSearchingTranscript, isTyping(in: window) else { return false }
            model.window.focusWaveform()
            return true
        case .upArrow?, .downArrow?:
            if window.firstResponder === model.window.waveform { model.window.focusFileList() }
            return false
        default: return false
        }
    }

    /// Not while an accent or a character is being composed.
    private func isTyping(in window: NSWindow) -> Bool {
        (window.firstResponder as? NSTextView)?.hasMarkedText() == false
    }

    /// Whether what has the keyboard leaves the action its shortcut.
    private func isAvailable(_ action: KeyAction, in window: NSWindow) -> Bool {
        guard let shortcut = model.keys[action] else { return false }
        let responder = window.firstResponder
        if responder is NSText {
            if action.isOccurrence { return (model.window.isSearchingTranscript || model.window.isSearchingDatabase) && isTyping(in: window) && (shortcut.isSafeWhileTyping || shortcut.isPlainArrow) }
            return action.worksWhileTyping && shortcut.isSafeWhileTyping
        }
        // The universe and the sidebar move with the arrows.
        if shortcut.isPlainArrow {
            if let universe = model.window.universe, responder === universe { return false }
            if let table = responder as? NSTableView, table !== model.window.fileTable { return false }
        }
        return true
    }

    /// false when there is nothing to do: the key goes on to what has the keyboard, or to the menus.
    private func perform(_ action: KeyAction, for event: NSEvent) -> Bool {
        if event.isARepeat, action.isDoneOnce { return true }
        switch action {
        case .previousOccurrence: return model.stepOccurrence(forward: false)
        case .nextOccurrence: return model.stepOccurrence(forward: true)
        case .play: model.togglePlayback()
        case .playFromStart: model.playFromStart()
        case .playFromSound: model.playFromSound()
        case .tapeBackward: return event.isARepeat || model.pressTapeKey(forward: false)
        case .tapeForward: return event.isARepeat || model.pressTapeKey(forward: true)
        case .jumpBackward: return model.jump(forward: false)
        case .jumpForward: return model.jump(forward: true)
        case .soloPrevious: model.stepSolo(down: false)
        case .soloNext: model.stepSolo(down: true)
        case .soloUnderMouse:
            guard let channel = model.window.channelUnderMouse else { return false }
            model.toggleSolo(channel)
        case .maximizeWaveform: model.window.maximizeWaveform()
        case .minimizeWaveform: model.window.minimizeWaveform()
        case .zoomIn: model.window.zoomIn()
        case .zoomOut: model.window.zoomOut()
        case .clearSelection: model.clearPortions()
        case .deletePoints: return model.deleteLinePointsInPortions()
        // With none, the menu's Undo and Redo.
        case .undoLineEdit: return model.undoEdit()
        case .redoLineEdit: return model.redoEdit()
        case .spot: model.spot()
        case .sendToSampler: model.sendToSampler()
        case .selectAll: model.window.selectAllFiles()
        case .search: model.window.focusSearch()
        case .showInFinder:
            guard model.file != nil else { return false }
            model.revealSelectedFile()
        case .addDatabase: model.chooseFolder()
        case .newTab: model.openTab()
        // With one tab, the menu's Close.
        case .closeTab: return model.closeCurrentTab()
        }
        return true
    }
}
