import Carbon.HIToolbox
import SwiftUI

/// The keys of the sampler's window: the computer's keyboard as a piano, also from the windows of its plugins, ← / → from track
/// to track, ⌫ to take the sound of the one selected out, Esc to close it (⌘Q does nothing there, so that
/// nothing is lost by accident), and the main window's keys that play, zoom, undo and redo. The MIDI keyboards play while it's open.
struct SamplerKeys: ViewModifier {
    let model: AppModel
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear(perform: start)
            .onDisappear(perform: stop)
            // The release of the keys would then go elsewhere. The rest goes on: a plugin is opened to be heard.
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { notification in
                if let window = notification.object as? NSWindow, isSampler(window) { model.sampler.releaseKeys() }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
                if let window = notification.object as? NSWindow, window === model.window.fileTable?.window { model.sampler.releaseAll() }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in model.sampler.releaseKeys() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in model.sampler.hearsMIDI = false }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.sampler.hearsMIDI = true }
    }

    private func start() {
        guard monitor == nil else { return }
        model.sampler.hearsMIDI = true
        model.sampler.midi.start()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
            MainActor.assumeIsolated { handle(event) } ? nil : event
        }
    }

    private func stop() {
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        model.sampler.midi.stop()
        model.sampler.releaseAll()
    }

    /// The sampler's window, or that of one of its plugins.
    private func isSampler(_ window: NSWindow) -> Bool {
        window === model.window.sampler || (window.delegate as? EffectWindow).map { model.sampler.owns($0.slot) } == true
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard let window = event.window else { return false }
        // Nothing of the sampler is kept: only the menu quits from there. A list over it is a window of its own.
        if event.type == .keyDown, event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "q",
           isSampler(window) || window.parent.map(isSampler) == true { return true }
        guard isSampler(window), window.attachedSheet == nil else { return false }
        if event.type == .keyUp {
            model.sampler.releaseKey(event.keyCode)
            return false
        }
        // Every key is for what is being typed: a value in a plugin, or a search, whose list gives its keys to this window. Esc closes that list.
        if window.firstResponder is NSText { return false }
        // With ⇧, the letters keep what they do elsewhere (⇧T zooms in).
        if event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]),
           model.sampler.pressKey(event.keyCode, isRepeat: event.isARepeat) { return true }
        // The other keys are the plugin's own.
        guard window === model.window.sampler else { return false }
        if model.sampler.layout.isArranging, let isHandled = arrange(event) { return isHandled }
        if event.keyCode == UInt16(kVK_Escape), event.modifierFlags.isDisjoint(with: KeyShortcut.modifierMask) {
            if model.sampler.isWiring {
                model.sampler.stopWiring()
                return true
            }
            // The surround panel first.
            if model.sampler.surround.isDrawing {
                model.sampler.surround.isDrawing = false
                return true
            }
            if model.sampler.isSurroundSeen {
                model.sampler.toggleSurround()
                return true
            }
            window.performClose(nil)
            return true
        }
        // One track after the other, and the master.
        if event.modifierFlags.isDisjoint(with: KeyShortcut.modifierMask), let step = event.specialKey == .leftArrow ? -1 : event.specialKey == .rightArrow ? 1 : nil {
            model.sampler.stepSelection(by: step)
            return true
        }
        // In the surround panel, the lines of the sources selected, never the sounds.
        if model.sampler.isSurroundSeen {
            if event.modifierFlags.isDisjoint(with: KeyShortcut.modifierMask), [kVK_Delete, kVK_ForwardDelete].contains(Int(event.keyCode)) {
                if !event.isARepeat { model.sampler.stopSources() }
                return true
            }
            if event.modifierFlags.intersection(KeyShortcut.modifierMask) == .command, event.charactersIgnoringModifiers?.lowercased() == "a" {
                model.sampler.selectSources(model.sampler.shownSources)
                return true
            }
        }
        // Without asking: ⌘Z brings it back.
        if event.modifierFlags.isDisjoint(with: KeyShortcut.modifierMask), [kVK_Delete, kVK_ForwardDelete].contains(Int(event.keyCode)), !event.isARepeat,
           model.sampler.clearSelection() { return true }
        for action in model.keys.actions(for: event) {
            switch action {
            case .play:
                if !event.isARepeat { model.sampler.togglePlayback() }
                return true
            case .zoomIn:
                model.sampler.viewport.zoom(by: 2)
                return true
            case .zoomOut:
                model.sampler.viewport.zoom(by: 0.5)
                return true
            // With none left, the menu's Undo and Redo.
            case .undoLineEdit: return model.sampler.undo()
            case .redoLineEdit: return model.sampler.redo()
            default: continue
            }
        }
        return false
    }

    /// While the modules are moved: what is undone is where they go, and nothing is cleared. nil: the key does what it always does.
    private func arrange(_ event: NSEvent) -> Bool? {
        let sampler = model.sampler
        if event.modifierFlags.isDisjoint(with: KeyShortcut.modifierMask) {
            switch Int(event.keyCode) {
            case kVK_Escape:
                sampler.arrangeModules(false)
                return true
            case kVK_Delete, kVK_ForwardDelete: return true
            default: break
            }
        }
        let actions = model.keys.actions(for: event)
        if actions.contains(.undoLineEdit) { sampler.layout.undo() } else if actions.contains(.redoLineEdit) { sampler.layout.redo() } else { return nil }
        return true
    }
}
