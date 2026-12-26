import AppKit
import Observation

/// Takes the next key pressed as the shortcut of an action. One for the whole Settings window: one shortcut is recorded at a time.
@MainActor @Observable
final class KeyRecorder {
    /// A shortcut that can't simply be given, shown under its action until the user answers.
    struct Problem: Equatable {
        let action: KeyAction
        let shortcut: KeyShortcut
        let conflict: KeyConflict
    }

    let keys: KeyBindings
    private(set) var recording: KeyAction?
    private(set) var problem: Problem?
    @ObservationIgnored private var monitor: Any?
    /// The window that had the keyboard when it started.
    @ObservationIgnored private weak var window: NSWindow?

    init(keys: KeyBindings) {
        self.keys = keys
    }

    func toggle(_ action: KeyAction) {
        if recording == action { cancel() } else { start(action) }
    }

    private func start(_ action: KeyAction) {
        cancel()
        recording = action
        window = NSApp.keyWindow
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.record(event) }
            return nil
        }
    }

    private func stop() {
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        recording = nil
    }

    /// Nothing is changed.
    func cancel() {
        stop()
        problem = nil
    }

    func windowResignedKey(_ resigned: NSWindow?) {
        if let window, resigned === window { cancel() }
    }

    func record(_ event: NSEvent) {
        guard let action = recording, !event.isARepeat else { return }
        if event.keyCode == 53, event.modifierFlags.isDisjoint(with: KeyShortcut.modifierMask) { return cancel() }
        // A modifier alone, or a key that can't be shown: wait for another one.
        guard let shortcut = KeyShortcut(event: event) else { return }
        propose(shortcut, for: action)
    }

    /// Given at once, or after the user's answer if it's already used.
    func propose(_ shortcut: KeyShortcut, for action: KeyAction) {
        cancel()
        if let conflict = keys.conflict(of: shortcut, for: action, in: NSApp.mainMenu) {
            problem = Problem(action: action, shortcut: shortcut, conflict: conflict)
        } else {
            keys.set(shortcut, for: action)
        }
    }

    /// Takes the shortcut from the actions that have it.
    func replace() {
        guard let problem, case .used = problem.conflict else { return }
        keys.set(problem.shortcut, for: problem.action)
        self.problem = nil
    }

    func remove(_ action: KeyAction) {
        cancel()
        keys.set(nil, for: action)
    }

    func resetAll() {
        cancel()
        keys.resetAll()
    }
}
