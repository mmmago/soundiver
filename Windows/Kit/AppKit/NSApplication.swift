import Foundation
import SDPlatform

// Dispatch's own, for whoever has a loop that isn't Foundation's.
@_silgen_name("_dispatch_get_main_queue_handle_4CF") private func mainQueueHandle() -> UnsafeMutableRawPointer?
@_silgen_name("_dispatch_main_queue_callback_4CF") private func drainMainQueue(_ message: UnsafeMutableRawPointer?)

public nonisolated(unsafe) let NSApp: NSApplication! = MainActor.assumeIsolated { NSApplication.shared }

@MainActor public final class NSApplication: NSResponder {
    public static let shared = NSApplication()
    public nonisolated static let didBecomeActiveNotification = Notification.Name("NSApplicationDidBecomeActive"), didResignActiveNotification = Notification.Name("NSApplicationDidResignActive")
    public nonisolated static let willTerminateNotification = Notification.Name("NSApplicationWillTerminate"), didFinishLaunchingNotification = Notification.Name("NSApplicationDidFinishLaunching")
    public enum ModalResponse: Int, Sendable { case OK = 1, cancel = 0 }

    public internal(set) var windows: [NSWindow] = []
    public private(set) weak var keyWindow: NSWindow?
    public var mainWindow: NSWindow? { keyWindow ?? windows.first { $0.kind == .window && $0.isVisible } }
    public private(set) var isActive = false
    public private(set) var currentEvent: NSEvent?
    public var mainMenu: NSMenu?
    public var windowsMenu: NSMenu?
    public var applicationIconImage: NSImage? = NSImage(named: "AppIcon")
    var clickNumber = 0
    private var queue: [NSEvent] = []
    var willTerminate: () -> Void = {}
    /// The one that quits the app when it closes.
    weak var mainAppWindow: NSWindow?

    private override init() {
        super.init()
        MainActor.assumeIsolated {
            sd_initialize()
            Bundle.resources.appending(path: "Fonts").filePath.replacing("/", with: "\\").withWide { sd_fonts_load($0) }
            sd_set_modal_handler { MainActor.assumeIsolated { NSApp.frame() } }
            sd_set_queue(mainQueueHandle()) { drainMainQueue(nil) }
            // Always, for a plug-in: it's in front when its DAW is.
            isActive = sd_is_hosted()
        }
    }
    public required init?(coder: NSCoder) { fatalError() }

    var scaleForPoints: CGFloat { (keyWindow ?? windows.first).map(\.backingScaleFactor) ?? 1 }

    public var appearance: NSAppearance? { didSet { if appearance != oldValue { appearanceChanged() } } }
    public var effectiveAppearance: NSAppearance { appearance ?? (sd_system_is_dark() ? .dark : .light) }
    func appearanceChanged() {
        for window in windows where window.sd != nil { sd_window_set_dark(window.sd, window.effectiveAppearance.isDark); window.contentView?.appearanceChanged(); window.invalidate() }
    }

    func setKey(_ window: NSWindow?) {
        guard window !== keyWindow else { return }
        if let former = keyWindow {
            keyWindow = nil
            let note = Notification(name: NSWindow.didResignKeyNotification, object: former)
            former.delegate?.windowDidResignKey(note)
            NotificationCenter.default.post(note)
            former.keyChanged()
        }
        keyWindow = window
        if let window {
            let note = Notification(name: NSWindow.didBecomeKeyNotification, object: window)
            window.delegate?.windowDidBecomeKey(note)
            NotificationCenter.default.post(note)
            window.keyChanged()
        }
    }
    func setActive(_ active: Bool) {
        guard active != isActive, !sd_is_hosted() else { return }
        isActive = active
        NotificationCenter.default.post(name: active ? Self.didBecomeActiveNotification : Self.didResignActiveNotification, object: self)
    }
    public func activate(ignoringOtherApps: Bool = true) { mainWindow?.makeKey() }
    func windowClosed(_ window: NSWindow) { if window === mainAppWindow { terminate(nil) } }

    // MARK: Events

    func post(_ event: NSEvent) {
        // Only the last place of the mouse counts when the app is late.
        if [.mouseMoved, .leftMouseDragged].contains(event.type), let last = queue.last, last.type == event.type, last.windowReference === event.windowReference { queue.removeLast() }
        queue.append(event)
    }
    public func postEvent(_ event: NSEvent, atStart: Bool) { if atStart { queue.insert(event, at: 0) } else { queue.append(event) } }

    public func sendEvent(_ event: NSEvent) {
        currentEvent = event
        var event: NSEvent? = event
        for monitor in NSEvent.monitors where event.map({ monitor.mask.contains(.init(type: $0.type)) }) == true { event = event.flatMap(monitor.handler) }
        if let event { event.window?.sendEvent(event) }
    }

    /// A key that is a plugin's, unless one of those that watch the keys takes it.
    func isTaken(_ event: NSEvent) -> Bool {
        currentEvent = event
        return NSEvent.monitors.contains { $0.mask.contains(.init(type: event.type)) && $0.handler(event) == nil }
    }

    private var lastFrame = 0.0
    /// What moves, then the windows that have changed.
    func frame() {
        let now = sd_time()
        if CADisplayLink.isAnyRunning, now - lastFrame > 0.004 { lastFrame = now; CADisplayLink.fire(at: now) }
        sd_render()
    }
    func wake() { windows.first { $0.isVisible }?.wake() }
    /// For the views to read again: with the next frame of any window, or at once when none is shown.
    func wakeForUpdates() { if let window = windows.first(where: \.isShown) { window.wake() } else { Task { @MainActor in Updates.flush() } } }
    /// Foundation's timers: those that are due, then how long it is until the next one. The loop here isn't Foundation's, which doesn't know Windows' messages.
    private func runTimers() -> TimeInterval { RunLoop.main.limitDate(forMode: .default).map { max(0, $0.timeIntervalSinceNow) } ?? .infinity }
    /// Until something comes, or the next frame.
    private func turn(until date: Date) -> Bool {
        var wait = min(1, date.timeIntervalSinceNow, runTimers())
        if !queue.isEmpty { wait = 0 } else if sd_needs_render() { wait = min(wait, sd_render_wait()) } else if CADisplayLink.isAnyRunning { wait = min(wait, max(0, lastFrame + 1.0 / 60 - sd_time())) }
        return sd_run_once(max(0, wait))
    }

    public func run() {
        NotificationCenter.default.post(name: Self.didFinishLaunchingNotification, object: self)
        while turn(until: .distantFuture) {
            if !queue.isEmpty, unsavedSince == nil { unsavedSince = sd_time() }
            while !queue.isEmpty { sendEvent(queue.removeFirst()) }
            Updates.flush()
            frame()
            savePreferences()
        }
        quit()
    }
    /// In a DAW, for each plug-in: what `run` does, a bit at a time, each time the DAW's loop comes here.
    public func startHosted() { sd_host_start { MainActor.assumeIsolated { NSApp.hostedTurn() } } }
    public func stopHosted() { sd_host_stop() }
    private var isInHostedTurn = false
    private func hostedTurn() {
        // What waits for events of its own (a menu, a button held) does all of this meanwhile.
        guard !isInHostedTurn else { return }
        isInHostedTurn = true
        defer { isInHostedTurn = false }
        _ = runTimers()
        if !queue.isEmpty, unsavedSince == nil { unsavedSince = sd_time() }
        while !queue.isEmpty { sendEvent(queue.removeFirst()) }
        Updates.flush()
        frame()
        savePreferences()
    }
    /// Foundation only writes them when it's asked to, here: a few seconds after something was done, so that they aren't lost if the app is killed.
    private func savePreferences() {
        guard let since = unsavedSince, sd_time() - since > 3 else { return }
        unsavedSince = nil
        UserDefaults.standard.synchronize()
        if sd_is_hosted() { savesPreferences() }
    }
    /// Those of a plug-in aren't the standard ones, which are the DAW's.
    public var savesPreferences: () -> Void = {}
    private var unsavedSince: Double?
    private func quit() {
        NotificationCenter.default.post(name: Self.willTerminateNotification, object: self)
        willTerminate()
        UserDefaults.standard.synchronize()
        exit(0)
    }
    /// For the tests, which have the main thread: what has come, for some time.
    public func runForTests(seconds: Double) {
        let end = Date(timeIntervalSinceNow: seconds)
        repeat { _ = turn(until: end); while !queue.isEmpty { sendEvent(queue.removeFirst()) }; frame() } while end.timeIntervalSinceNow > 0
    }
    public func terminate(_ sender: Any?) { sd_quit() }

    /// Waits for one of these events; the others are lost, as they are for a slider that is being dragged.
    public func nextEvent(matching mask: NSEvent.EventTypeMask, until date: Date?, inMode mode: RunLoop.Mode, dequeue: Bool) -> NSEvent? {
        let end = date ?? .distantPast
        while true {
            if let index = queue.firstIndex(where: { mask.contains(.init(type: $0.type)) }) {
                let event = queue[index]
                if dequeue {
                    // Keys come first for some, and stay for the others.
                    queue.removeAll { $0 === event || ($0.type == .mouseMoved && mask.contains(.leftMouseDragged)) }
                    currentEvent = event
                }
                return event
            }
            if end.timeIntervalSinceNow <= 0 { return nil }
            guard turn(until: end) else { sd_quit(); return nil }
            frame()
        }
    }
    public func sendAction(_ action: Selector, to target: Any?, from sender: Any?) -> Bool { action.call(target as AnyObject?, sender); return true }
    public func orderFrontStandardAboutPanel(_ sender: Any?) {}
    public func hide(_ sender: Any?) {}
}

extension RunLoop.Mode { public static let eventTracking = RunLoop.Mode("NSEventTrackingRunLoopMode"), modalPanel = RunLoop.Mode("NSModalPanelRunLoopMode") }

extension NSWindow {
    /// In front or not: some of what it shows is gray when it isn't.
    func keyChanged() { invalidate(); strip?.changed(); contentView?.keyWindowChanged() }
}
extension NSView { func keyWindowChanged() { (self as? any KeyWindowWatcher)?.keyWindowDidChange(); subviews.forEach { $0.keyWindowChanged() } } }
@MainActor protocol KeyWindowWatcher { func keyWindowDidChange() }
