import Carbon.HIToolbox
import SwiftUI

/// The keys of the sampler in the window of a DAW, which has its own: only while the mouse is over it, and never Space nor what plays the DAW. The notes, only with "Computer Keys".
struct SamplerPluginKeys: ViewModifier {
    let model: AppModel
    @State private var monitor: Any?

    private var sampler: SamplerModel { model.sampler }

    func body(content: Content) -> some View {
        content
            .onAppear(perform: start)
            .onDisappear(perform: stop)
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { if $0.object as? NSWindow === model.window.sampler { sampler.releaseKeys() } }
            .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in sampler.releaseKeys() }
    }

    private func start() {
        guard monitor == nil else { return }
        // AudioSuite has no MIDI track: the keyboards play it, as in the app.
        if sampler.player.host == nil { sampler.midi.start() }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in MainActor.assumeIsolated { handle(event) } ? nil : event }
    }

    private func stop() {
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        if sampler.player.host == nil { sampler.midi.stop() }
        sampler.releaseKeys()
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard let window = event.window, window === model.window.sampler, window.attachedSheet == nil else { return false }
        if event.type == .keyUp {
            sampler.releaseKey(event.keyCode)
            return false
        }
        guard !(window.firstResponder is NSText), let content = window.contentView, let view = sampler.viewport.waveform?.enclosingPlugin,
              view.frame(in: content).contains(window.mouseLocationOutsideOfEventStream) else { return false }
        let isPlain = event.modifierFlags.isDisjoint(with: KeyShortcut.modifierMask)
        if isPlain, sampler.pressKey(event.keyCode, isRepeat: event.isARepeat) { return true }
        let actions = model.keys.actions(for: event)
        if sampler.layout.isArranging {
            if isPlain, Int(event.keyCode) == kVK_Escape {
                sampler.arrangeModules(false)
                return true
            }
            if actions.contains(.undoLineEdit) { return sampler.layout.undo() }
            if actions.contains(.redoLineEdit) { return sampler.layout.redo() }
            return false
        }
        if isPlain, Int(event.keyCode) == kVK_Escape { return escape() }
        if isPlain, [kVK_Delete, kVK_ForwardDelete].contains(Int(event.keyCode)), !event.isARepeat {
            guard sampler.isSurroundSeen else { return sampler.clearSelection() }
            sampler.stopSources()
            return true
        }
        // With none left, the DAW's.
        if actions.contains(.undoLineEdit) { return sampler.undo() }
        if actions.contains(.redoLineEdit) { return sampler.redo() }
        return false
    }

    /// What is under way, or the surround panel. Otherwise it's the DAW's.
    private func escape() -> Bool {
        if sampler.isWiring { sampler.stopWiring() } else if sampler.surround.isDrawing { sampler.surround.isDrawing = false } else if sampler.isSurroundSeen { sampler.toggleSurround() } else { return false }
        return true
    }
}

private extension NSView {
    var enclosingPlugin: PluginView? { sequence(first: self as NSView, next: \.superview).lazy.compactMap { $0 as? PluginView }.first }
    /// In the window.
    func frame(in content: NSView) -> CGRect { convert(bounds, to: nil) }
}
