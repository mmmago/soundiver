import AppKit

/// The modifier keys held while the mouse is over a view, so that what a click with them would change can be shown before the click
/// (⌘ over the pan knob shows the width). `changed` is called when the mouse comes or goes, and when a key is pressed or released over it.
@MainActor final class HoverKeys: NSResponder {
    private weak var view: NSView?
    private var area: NSTrackingArea?
    private var monitor: Any?
    private(set) var isInside = false
    /// Only those that matter: ⌘, ⌥, ⌃ and ⇧.
    private(set) var flags: NSEvent.ModifierFlags = []
    var changed: (() -> Void)?

    init(view: NSView) {
        self.view = view
        super.init()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// From the view's `updateTrackingAreas`.
    func updateTrackingArea() {
        guard let view else { return }
        if let area { view.removeTrackingArea(area) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil)
        view.addTrackingArea(area)
        self.area = area
    }

    override func mouseEntered(with event: NSEvent) {
        isInside = true
        flags = Self.relevant(NSEvent.modifierFlags)
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                MainActor.assumeIsolated { self?.update(event.modifierFlags) }
                return event
            }
        }
        changed?()
    }

    override func mouseExited(with event: NSEvent) {
        isInside = false
        flags = []
        stopMonitoring()
        changed?()
    }

    private func update(_ flags: NSEvent.ModifierFlags) {
        let flags = Self.relevant(flags)
        guard flags != self.flags else { return }
        self.flags = flags
        changed?()
    }

    private func stopMonitoring() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private static func relevant(_ flags: NSEvent.ModifierFlags) -> NSEvent.ModifierFlags {
        flags.intersection([.command, .option, .control, .shift])
    }

    isolated deinit {
        stopMonitoring()
    }
}
