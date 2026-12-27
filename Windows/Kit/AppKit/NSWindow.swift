import Foundation
import SDPlatform

@MainActor public protocol NSWindowDelegate: AnyObject {
    func windowWillClose(_ notification: Notification)
    func windowShouldClose(_ sender: NSWindow) -> Bool
    func windowDidResize(_ notification: Notification)
    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize
    func windowDidBecomeKey(_ notification: Notification)
    func windowDidResignKey(_ notification: Notification)
}
extension NSWindowDelegate {
    public func windowWillClose(_ notification: Notification) {}
    public func windowShouldClose(_ sender: NSWindow) -> Bool { true }
    public func windowDidResize(_ notification: Notification) {}
    public func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize { frameSize }
    public func windowDidBecomeKey(_ notification: Notification) {}
    public func windowDidResignKey(_ notification: Notification) {}
}

@MainActor public final class NSScreen {
    private let sd: OpaquePointer?
    init(_ sd: OpaquePointer?) { self.sd = sd }
    public static var main: NSScreen? { NSScreen(NSApp.keyWindow?.sd) }
    public static var screens: [NSScreen] { [NSScreen(nil)] }
    /// The room for windows, y up from the bottom of the main screen's.
    public var visibleFrame: NSRect { Self.flipped(CGRect(sd_screen_frame(sd))) }
    public var frame: NSRect { visibleFrame }
    public var backingScaleFactor: CGFloat { sd.map { sd_window_scale($0) } ?? 1 }

    /// Windows' screens go down, macOS's go up from the bottom of the main one.
    private static var height: CGFloat { let f = sd_screen_frame(nil); return f.y + f.height }
    static func flipped(_ p: CGPoint) -> CGPoint { let s = NSApp.scaleForPoints; return CGPoint(x: p.x / s, y: height - p.y / s) }
    static func flipped(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height) }
}

@MainActor open class NSWindow: NSResponder {
    public struct StyleMask: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let borderless: Self = [], titled = Self(rawValue: 1), closable = Self(rawValue: 2), miniaturizable = Self(rawValue: 4), resizable = Self(rawValue: 8), utilityWindow = Self(rawValue: 16)
        public static let nonactivatingPanel = Self(rawValue: 128), fullSizeContentView = Self(rawValue: 1 << 15), fullScreen = Self(rawValue: 1 << 14)
    }
    public enum BackingStoreType: UInt, Sendable { case buffered = 2 }
    public enum OrderingMode: Int, Sendable { case above = 1, below = -1, out = 0 }
    public struct Level: RawRepresentable, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let normal = Self(rawValue: 0), floating = Self(rawValue: 3), popUpMenu = Self(rawValue: 101) }
    public enum TitleVisibility: Sendable { case visible, hidden }
    public nonisolated static let didBecomeKeyNotification = Notification.Name("NSWindowDidBecomeKey"), didResignKeyNotification = Notification.Name("NSWindowDidResignKey")
    public nonisolated static let willCloseNotification = Notification.Name("NSWindowWillClose"), didResizeNotification = Notification.Name("NSWindowDidResize"), didChangeOcclusionStateNotification = Notification.Name("NSWindowDidChangeOcclusionState")
    public nonisolated static let willBeginSheetNotification = Notification.Name("NSWindowWillBeginSheet")

    /// Its kind for `sd_window_create`.
    public enum Kind: Int32, Sendable { case window, menu, popover, dialog, inside }
    public let kind: Kind
    private(set) var sd: OpaquePointer!
    public private(set) var windowNumber = 0
    private static var numbers = 0
    public weak var delegate: (any NSWindowDelegate)?
    public var styleMask: StyleMask
    public var level = Level.normal
    public var title = "" { didSet { title.withWide { sd_window_set_title(sd, $0) }; invalidate() } }
    public var titleVisibility = TitleVisibility.visible, titlebarAppearsTransparent = false
    public var isMovable = true, isMovableByWindowBackground = false, isReleasedWhenClosed = true, hidesOnDeactivate = false, becomesKeyOnlyIfNeeded = false, isRestorable = false
    public var acceptsMouseMovedEvents = true
    public var backgroundColor: NSColor? = .windowBackgroundColor { didSet { invalidate() } }
    public var isOpaque = true, hasShadow = true
    public var animationBehavior = 0
    public var tabbingMode = 0
    public var identifier: NSUserInterfaceItemIdentifier?
    public weak var parent: NSWindow?
    public private(set) var childWindows: [NSWindow]? = []
    public internal(set) var attachedSheet: NSWindow?
    public weak var sheetParent: NSWindow?
    public var appearance: NSAppearance?
    public var effectiveAppearance: NSAppearance { appearance ?? NSApp.effectiveAppearance }
    /// Follows the mouse until its button is released, as by its title.
    func moveWithMouse() { if isMovable { sd_window_drag(sd) } }
    public func performDrag(with event: NSEvent) { moveWithMouse() }
    open var isVisible: Bool { sd != nil && sd_window_is_visible(sd) }
    /// Seen on the screen: neither hidden nor minimized.
    var isShown: Bool { isVisible && !sd_window_is_minimized(sd) }
    public var isMiniaturized: Bool { sd_window_is_minimized(sd) }
    open var isKeyWindow: Bool { NSApp.keyWindow === self }
    public var isMainWindow: Bool { isKeyWindow }
    open var canBecomeKey: Bool { kind != .menu }
    public var backingScaleFactor: CGFloat { sd_window_scale(sd) }
    public var screen: NSScreen? { NSScreen(sd) }
    public var colorSpace: NSColorSpace? { .sRGB }

    /// What is above the content: the menus, the title and the buttons of the window.
    var strip: TitleStrip?
    /// The room it takes: none when it's over the content.
    var stripHeight: CGFloat { strip.map { $0.isOver ? 0 : $0.height } ?? 0 }
    func stripMoved() { fitContent(); limit(); invalidate() }

    public convenience init(contentRect: NSRect, styleMask: StyleMask, backing: BackingStoreType, defer: Bool) { self.init(contentRect: contentRect, styleMask: styleMask, kind: .window, owner: nil) }
    public init(contentRect: NSRect, styleMask: StyleMask, kind: Kind, owner: NSWindow?) {
        self.kind = kind
        self.styleMask = styleMask
        super.init()
        Self.numbers += 1
        windowNumber = Self.numbers
        parent = owner
        if kind == .window, styleMask.contains(.titled) { strip = TitleStrip(window: self) }
        sd = [0].withUnsafeBufferPointer { sd_window_create($0.baseAddress!, SDRect(), kind.rawValue, owner?.sd, Unmanaged.passUnretained(self).toOpaque(), windowEvent, windowHit) }
        setFrame(NSRect(origin: contentRect.origin, size: CGSize(width: contentRect.width, height: contentRect.height + stripHeight)), display: false)
        sd_window_set_dark(sd, effectiveAppearance.isDark)
        contentView = NSView(frame: NSRect(origin: .zero, size: contentRect.size))
        NSApp.windows.append(self)
    }
    /// The window of a plug-in, inside that of the DAW (an `HWND`), as large as it.
    public init(inside parent: UnsafeMutableRawPointer, scale: Double) {
        kind = .inside
        styleMask = .borderless
        super.init()
        Self.numbers += 1
        windowNumber = Self.numbers
        sd = sd_window_create_inside(parent, scale, Unmanaged.passUnretained(self).toOpaque(), windowEvent, windowHit)
        contentView = NSView(frame: NSRect(origin: .zero, size: contentSize))
        NSApp.windows.append(self)
    }
    public func setSizeInside(_ size: NSSize, scale: Double) { sd_window_set_size_inside(sd, size.width, size.height, scale) }
    /// The DAW takes it out.
    public func removeFromHost() { destroy() }
    public required init?(coder: NSCoder) { fatalError() }

    // MARK: Content

    public var contentView: NSView? {
        didSet {
            oldValue?.move(to: nil)
            guard let contentView else { return }
            contentView.nextResponder = self
            contentView.move(to: self)
            fitContent()
        }
    }
    public var contentViewController: NSViewController? { didSet { if let view = contentViewController?.view { contentView = view } } }
    private var contentSize: CGSize { let f = sd_window_frame(sd); return CGSize(width: f.width, height: max(0, f.height - stripHeight)) }
    private func fitContent() { if !isMiniaturized { contentView?.frame = NSRect(origin: .zero, size: contentSize) } }

    // MARK: Place

    public var frame: NSRect { NSScreen.flipped(CGRect(sd_window_frame(sd))) }
    open func setFrame(_ frame: NSRect, display: Bool) { sd_window_set_frame(sd, NSScreen.flipped(frame).sd) }
    public func setFrame(_ frame: NSRect, display: Bool, animate: Bool) { setFrame(frame, display: display) }
    public func setFrameOrigin(_ point: NSPoint) { setFrame(NSRect(origin: point, size: frame.size), display: true) }
    public func setFrameTopLeftPoint(_ point: NSPoint) { setFrame(NSRect(x: point.x, y: point.y - frame.height, width: frame.width, height: frame.height), display: true) }
    /// The top left corner stays.
    public func setContentSize(_ size: NSSize) {
        let f = sd_window_frame(sd)
        sd_window_set_frame(sd, SDRect(x: f.x, y: f.y, width: size.width, height: size.height + stripHeight))
    }
    public func contentRect(forFrameRect rect: NSRect) -> NSRect { NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - stripHeight) }
    public func frameRect(forContentRect rect: NSRect) -> NSRect { NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + stripHeight) }
    public var contentLayoutRect: NSRect { NSRect(origin: .zero, size: contentSize) }
    public var contentMinSize = CGSize.zero { didSet { limit() } }
    public var contentMaxSize = CGSize(width: CGFloat.infinity, height: .infinity) { didSet { limit() } }
    public var minSize: NSSize { get { contentMinSize } set { contentMinSize = newValue } }
    private func limit() {
        sd_window_set_minimum(sd, max(1, contentMinSize.width), max(1, contentMinSize.height + stripHeight), contentMaxSize.width.isFinite ? contentMaxSize.width : 0, contentMaxSize.height.isFinite ? contentMaxSize.height + stripHeight : 0)
        // It grows when it has to.
        let now = contentSize
        if now.width < contentMinSize.width - 0.5 || now.height < contentMinSize.height - 0.5 { setContentSize(CGSize(width: max(now.width, contentMinSize.width), height: max(now.height, contentMinSize.height))) }
    }
    public func center() {
        let screen = CGRect(sd_screen_frame(parent?.sd ?? sd)), size = sd_window_frame(sd)
        sd_window_set_frame(sd, SDRect(x: screen.midX - size.width / 2, y: max(screen.minY, screen.midY - size.height / 2 - screen.height * 0.04), width: size.width, height: size.height))
    }
    public func convertPoint(fromScreen p: NSPoint) -> NSPoint { let f = frame; return NSPoint(x: p.x - f.minX, y: p.y - f.minY) }
    public func convertPoint(toScreen p: NSPoint) -> NSPoint { let f = frame; return NSPoint(x: p.x + f.minX, y: p.y + f.minY) }
    public func convertToScreen(_ r: NSRect) -> NSRect { NSRect(origin: convertPoint(toScreen: r.origin), size: r.size) }
    public var mouseLocationOutsideOfEventStream: NSPoint { convertPoint(fromScreen: NSEvent.mouseLocation) }

    // MARK: Showing it

    open func makeKeyAndOrderFront(_ sender: Any?) {
        if isMiniaturized || isVisible { sd_window_activate(sd) } else { layoutIfNeeded(); sd_window_show(sd, true) }
        invalidate()
    }
    public func orderFront(_ sender: Any?) { if !isVisible { layoutIfNeeded(); sd_window_show(sd, false) } }
    public func orderFrontRegardless() { orderFront(nil) }
    public func orderBack(_ sender: Any?) { orderFront(nil) }
    public func makeKey() { sd_window_activate(sd) }
    public func orderOut(_ sender: Any?) { sd_window_hide(sd); if NSApp.keyWindow === self { NSApp.setKey(nil) } }
    public func miniaturize(_ sender: Any?) { sd_window_minimize(sd) }
    public func deminiaturize(_ sender: Any?) { sd_window_activate(sd) }
    public func zoom(_ sender: Any?) { sd_window_toggle_maximized(sd) }
    public func performClose(_ sender: Any?) { if attachedSheet == nil, delegate?.windowShouldClose(self) ?? true { close() } }
    var closed: () -> Void = {}
    open func close() {
        guard sd != nil, NSApp.windows.contains(where: { $0 === self }) else { return }
        let note = Notification(name: Self.willCloseNotification, object: self)
        delegate?.windowWillClose(note)
        NotificationCenter.default.post(note)
        closed()
        orderOut(nil)
        NSApp.windowClosed(self)
    }
    /// It's never used again.
    func destroy() {
        contentView = nil
        NSApp.windows.removeAll { $0 === self }
        if NSApp.keyWindow === self { NSApp.setKey(nil) }
        if let sd { sd_window_destroy(sd) }
        sd = nil
    }
    public func addChildWindow(_ window: NSWindow, ordered: OrderingMode) { childWindows?.append(window); window.parent = self }
    public func removeChildWindow(_ window: NSWindow) { childWindows?.removeAll { $0 === window } }

    /// Over it, which waits.
    func show(sheet: NSWindow) {
        NotificationCenter.default.post(name: Self.willBeginSheetNotification, object: self)
        attachedSheet = sheet
        sheet.sheetParent = self
        let mine = CGRect(sd_window_frame(sd)), size = sd_window_frame(sheet.sd)
        sd_window_set_frame(sheet.sd, SDRect(x: mine.midX - size.width / 2, y: max(mine.minY, mine.midY - size.height / 2), width: size.width, height: size.height))
        sheet.makeKeyAndOrderFront(nil)
        sd_window_set_enabled(sd, false)
    }
    /// Those that wait for it to be over.
    var afterSheet: [() -> Void] = []
    func end(sheet: NSWindow) {
        guard attachedSheet === sheet else { return }
        attachedSheet = nil
        // Before it goes: Windows would give the keyboard to another app.
        sd_window_set_enabled(sd, true)
        sd_window_activate(sd)
        sheet.destroy()
        if !afterSheet.isEmpty { Updates.after(afterSheet.removeFirst()) }
    }

    // MARK: Drawing

    /// All of it is to be drawn again.
    func invalidate() { isWhole = true; wake() }
    /// Only what is drawn by this view, which stays where it is.
    func invalidate(_ view: NSView) { if !isWhole { changed[ObjectIdentifier(view)] = WeakView(view: view) }; wake() }
    /// Only this layer of a view: a playhead, without the waveform it's on.
    func invalidate(_ layer: CALayer, in view: NSView) {
        wake()
        guard !isWhole, changed[ObjectIdentifier(view)] == nil else { return }
        var known = layers[ObjectIdentifier(view)] ?? (WeakView(view: view), [:], [])
        guard known.layers.updateValue(layer, forKey: ObjectIdentifier(layer)) == nil else { return }
        if known.layers.count > 8 { layers[ObjectIdentifier(view)] = nil; return invalidate(view) }
        let scale = backingScaleFactor
        if let drawn = layer.drawn { known.areas.append(CGRect(x: drawn.minX / scale, y: drawn.minY / scale - stripHeight, width: drawn.width / scale, height: drawn.height / scale)) }
        layers[ObjectIdentifier(view)] = known
    }
    /// What was at this place of it isn't any more. As `shownArea`, before it goes.
    func invalidate(area: CGRect?) { guard !isWhole, let area else { return }; if areas.count < 40 { areas.append(area); wake() } else { invalidate() } }
    /// Something may have to be done with the next frame, before it's known whether anything is drawn.
    func wake() { if let sd { sd_window_invalidate(sd) } }
    private(set) var isWhole = true
    private var areas: [CGRect] = []
    private var changed: [ObjectIdentifier: WeakView] = [:]
    /// By view, with where they were.
    private var layers: [ObjectIdentifier: (view: WeakView, layers: [ObjectIdentifier: CALayer], areas: [CGRect])] = [:]
    /// The part of the window that is being drawn, in pixels: the views that aren't in it have nothing to do.
    private(set) static var part: CGRect?
    /// Their number, whatever the window.
    private(set) static var picture = 1
    private var rendersAgain = false
    /// Something in it goes on moving.
    func keepRendering() { rendersAgain = true }
    public func layoutIfNeeded() {
        for _ in 0..<8 {
            Updates.flush()
            contentView?.layoutSubtreeIfNeeded()
            if contentView?.needsLayout != true, !Updates.isPending { break }
        }
    }
    public func display() { invalidate() }
    public func displayIfNeeded() {}

    /// The views of SwiftUI in it, some of which move.
    private var hosts: [ObjectIdentifier: WeakHost] = [:]
    private struct WeakHost { weak var view: HostView? }
    func hosts(_ view: HostView, _ isIn: Bool) { hosts[ObjectIdentifier(view)] = isIn ? WeakHost(view: view) : nil }

    /// The windows of Windows' own that are in it, which follow their views.
    private var natives: [ObjectIdentifier: WeakView] = [:]
    func natives(_ view: NativeView, _ isIn: Bool) { natives[ObjectIdentifier(view)] = isIn ? WeakView(view: view) : nil }

    fileprivate func render() {
        for host in Array(hosts.values) where host.view?.nextFrame() == true { keepRendering() }
        layoutIfNeeded()
        for native in natives.values { (native.view as? NativeView)?.place() }
        var background = SDColor.clear
        effectiveAppearance.performAsCurrentDrawingAppearance { background = (backgroundColor ?? .windowBackgroundColor).resolved() }
        for host in hosts.values { host.view?.tellChanges() }
        Self.picture += 1
        for case let (view?, moved, former) in layers.map({ ($0.value.view.view, $0.value.layers.values, $0.value.areas) }) where !isWhole && changed[ObjectIdentifier(view)] == nil {
            self.areas += former + moved.compactMap { $0.extentInView.flatMap(view.shownArea(of:)) }
        }
        layers = [:]
        let areas = isWhole ? [] : (self.areas + changed.values.compactMap { $0.view?.shownArea }).map { SDRect(x: $0.minX, y: $0.minY + stripHeight, width: $0.width, height: $0.height) }
        changed = [:]
        self.areas = []
        var passes: Int32 = 0
        if let context = sd_window_begin(sd, areas, isWhole ? -1 : Int32(areas.count), &passes) {
            isWhole = false
            for pass in 0..<passes {
                let part = sd_window_pass(sd, context, pass, background)
                Self.part = CGRect(x: part.x, y: part.y, width: part.width, height: part.height)
                draw(in: CGContext(sd: context))
            }
            Self.part = nil
            sd_window_end(sd)
        }
        if rendersAgain { rendersAgain = false; wake() }
    }
    private func draw(in context: CGContext) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            sd_context_save(context.sd)
            context.translateBy(x: 0, y: stripHeight)
            contentView?.render(in: context)
            sd_context_restore(context.sd)
            strip?.draw(in: context, width: CGFloat(sd_window_frame(sd).width))
            if kind != .window, kind != .inside { drawBorder(in: context) }
        }
    }
    /// Of what is laid over the others: Windows only gives them a shadow, and none at all without a graphics card.
    private func drawBorder(in context: CGContext) {
        let size = sd_window_frame(sd)
        NSGraphicsContext.with(context, flipped: true) {
            (effectiveAppearance.isDark ? NSColor(white: 1, alpha: 0.16) : NSColor(white: 0, alpha: 0.16)).setStroke()
            let path = NSBezierPath(roundedRect: CGRect(x: 0.5, y: 0.5, width: size.width - 1, height: size.height - 1), xRadius: 7.5, yRadius: 7.5)
            path.lineWidth = 1
            path.stroke()
        }
    }
    /// What it shows, for the tests and the pictures of the notes.
    public func snapshot() -> CGImage? {
        layoutIfNeeded()
        let size = sd_window_frame(sd), scale = Double(backingScaleFactor)
        var background = SDColor.clear
        effectiveAppearance.performAsCurrentDrawingAppearance { background = (backgroundColor ?? .windowBackgroundColor).resolved() }
        guard let context = sd_offscreen_begin(Int32(size.width * scale), Int32(size.height * scale), scale, background) else { return nil }
        draw(in: CGContext(sd: context))
        return sd_offscreen_end(context).map(CGImage.init(sd:))
    }

    // MARK: Keyboard

    public private(set) var firstResponder: NSResponder?
    public var initialFirstResponder: NSView?
    @discardableResult public func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        // A text field gives the keyboard to its editor.
        guard firstResponder !== responder || responder == nil else { return true }
        let former = firstResponder
        if let former, former !== self, !former.resignFirstResponder() { return false }
        // Resigning may have given it to another one.
        if firstResponder !== former, responder == nil { return true }
        firstResponder = nil
        if let responder, responder !== self, responder.becomeFirstResponder() { if firstResponder == nil { firstResponder = responder } } else if firstResponder == nil { firstResponder = self }
        focusChanged()
        invalidate()
        return firstResponder !== self || responder == nil
    }
    var focusObservers: [ObjectIdentifier: () -> Void] = [:]
    private func focusChanged() { for observer in Array(focusObservers.values) { observer() } }
    /// The next view that takes the keyboard, for Tab.
    func selectNextKeyView(backwards: Bool) {
        var views: [NSView] = []
        func gather(_ view: NSView) { guard !view.isHidden else { return }; if view.canBecomeKeyView { views.append(view) }; view.subviews.forEach(gather) }
        contentView.map(gather)
        views.sort { let a = $0.toRoot($0.bounds.origin), b = $1.toRoot($1.bounds.origin); return (a.y / 20).rounded() == (b.y / 20).rounded() ? a.x < b.x : a.y < b.y }
        guard !views.isEmpty else { return }
        let owner = (firstResponder as? NSTextView)?.field ?? firstResponder as? NSView
        let index = views.firstIndex { $0 === owner }
        makeFirstResponder(views[index.map { ($0 + (backwards ? -1 : 1) + views.count) % views.count } ?? (backwards ? views.count - 1 : 0)])
    }
    public func selectNextKeyView(_ sender: Any?) { selectNextKeyView(backwards: false) }

    // MARK: Events

    /// Where the button of the mouse was pressed: it gets all that follows.
    private var pressed: NSView?
    private weak var hovered: NSView?
    private var tracking: [ObjectIdentifier: WeakView] = [:]
    private struct WeakView { weak var view: NSView? }

    func trackingChanged(of view: NSView) { tracking[ObjectIdentifier(view)] = view.trackingAreas.isEmpty ? nil : WeakView(view: view) }
    func forget(_ view: NSView) { tracking[ObjectIdentifier(view)] = nil; if pressed === view { pressed = nil } }
    public func invalidateCursorRects(for view: NSView) { cursorChanged = true }
    private var cursorChanged = false

    /// What a click there is for. From the bottom of the content, as macOS's: the root's own space may go down.
    public func view(at place: NSPoint) -> NSView? { contentView.flatMap { $0.hitTest($0.superview == nil ? $0.fromRoot(CGPoint(x: place.x, y: $0.frame.height - place.y)) : place) } }
    /// Where what says this and nothing else is, for the tests, which click there. From the bottom too.
    public func frame(of words: String) -> NSRect? {
        layoutIfNeeded()
        for host in hosts.values.compactMap(\.view) {
            guard let box = host.root.first(where: { $0.isShown && $0.words == words }) else { continue }
            return host.convert(box.frameInHost, to: nil)
        }
        return nil
    }
    /// The next of these events, once it comes.
    public func nextEvent(matching mask: NSEvent.EventTypeMask) -> NSEvent? { NSApp.nextEvent(matching: mask, until: .distantFuture, inMode: .eventTracking, dequeue: true) }

    open func sendEvent(_ event: NSEvent) {
        func target() -> NSView? { view(at: event.locationInWindow) }
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            Tooltip.silence()
            guard let view = target() else { return }
            pressed = view
            if event.type != .rightMouseDown || view.acceptsFirstResponder, let taker = sequence(first: view, next: \.superview).first(where: { $0.acceptsFirstResponder }), taker.takesFocusFromClicks, firstResponder !== taker,
               (firstResponder as? NSTextView)?.field !== taker { makeFirstResponder(taker) }
            switch event.type { case .leftMouseDown: view.mouseDown(with: event); case .rightMouseDown: view.rightMouseDown(with: event); default: view.otherMouseDown(with: event) }
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            let view = pressed
            if NSEvent.pressedMouseButtons == 0 { pressed = nil }
            switch event.type { case .leftMouseUp: view?.mouseUp(with: event); case .rightMouseUp: view?.rightMouseUp(with: event); default: view?.otherMouseUp(with: event) }
            track(event)
        case .leftMouseDragged: pressed?.mouseDragged(with: event)
        case .rightMouseDragged: pressed?.rightMouseDragged(with: event)
        case .otherMouseDragged: pressed?.otherMouseDragged(with: event)
        case .mouseMoved, .mouseExited: track(event)
        case .scrollWheel: Tooltip.silence(); target()?.scrollWheel(with: event); track(event)
        case .magnify: target()?.magnify(with: event)
        case .keyDown:
            Tooltip.silence()
            if let view = firstResponder as? NSView, view.performKeyEquivalent(with: event) { return }
            if contentView?.performKeyEquivalent(with: event) == true { return }
            if NSApp.mainMenu?.performKeyEquivalent(with: event) == true { return }
            if event.specialKey == .tab || event.specialKey == .backTab, !(firstResponder is NSText), event.modifierFlags.isDisjoint(with: [.command, .option]) { selectNextKeyView(backwards: event.modifierFlags.contains(.shift)); return }
            (firstResponder ?? self).keyDown(with: event)
        case .keyUp: (firstResponder ?? self).keyUp(with: event)
        case .flagsChanged: (firstResponder ?? self).flagsChanged(with: event)
        default: break
        }
    }
    open override func keyDown(with event: NSEvent) { if event.keyCode == 0x35 { cancelOperation(nil) } }
    open override func cancelOperation(_ sender: Any?) {}

    /// Tells the views that watch the mouse, and shows the right cursor.
    private func track(_ event: NSEvent) {
        let isOut = event.type == .mouseExited || !isEnabled
        let root = CGPoint(x: event.locationInWindow.x, y: (contentView?.frame.height ?? 0) - event.locationInWindow.y)
        var cursorAsked = false
        for view in tracking.values.compactMap(\.view) {
            let inside = !isOut && !view.isHiddenOrHasHiddenAncestor && view.visibleRect.contains(view.fromRoot(root))
            for area in view.trackingAreas {
                let isActive = isKeyWindow || !area.options.isDisjoint(with: [.activeAlways, .activeInActiveApp])
                let isInside = isActive && inside && (area.options.contains(.inVisibleRect) || area.rect.contains(view.fromRoot(root)))
                let owner = area.ownerReference ?? view
                if isInside != area.isInside {
                    area.isInside = isInside
                    if area.options.contains(.mouseEnteredAndExited) {
                        let crossing = NSEvent(type: isInside ? .mouseEntered : .mouseExited, location: event.locationInWindow, modifiers: event.modifierFlags, window: self)
                        crossing.trackingArea = area
                        if isInside { owner.mouseEntered(with: crossing) } else { owner.mouseExited(with: crossing) }
                    }
                }
                if isInside, area.options.contains(.mouseMoved), event.type == .mouseMoved { owner.mouseMoved(with: event) }
                if isInside, area.options.contains(.cursorUpdate), !cursorAsked, contentView?.hitTest(contentView!.fromRoot(root)).map({ $0.isDescendant(of: view) }) == true { NSCursor.arrow.set(); owner.cursorUpdate(with: event); cursorAsked = true }
            }
        }
        guard !isOut, let content = contentView else { return }
        let view = content.hitTest(content.fromRoot(root))
        hovered = view
        if !cursorAsked { cursor(at: root, in: view).set() }
        Tooltip.follow(view, at: root, in: self)
    }
    private func cursor(at root: CGPoint, in view: NSView?) -> NSCursor {
        for view in sequence(first: view, next: { $0?.superview }) {
            guard let view else { break }
            if let cursor = view.cursor(at: view.fromRoot(root)) { return cursor }
        }
        return .arrow
    }
    var isEnabled: Bool { attachedSheet == nil }

    /// What Windows says, as events of the app. Returns whether it was used.
    fileprivate func handle(_ e: SDEvent) -> Bool {
        // Windows sends some while it makes the window.
        guard sd != nil else { return false }
        let place = CGPoint(x: e.x, y: Double(sd_window_frame(sd).height) - e.y), flags = NSEvent.ModifierFlags(windows: e.modifiers)
        func make(_ type: NSEvent.EventType) -> NSEvent { NSEvent(type: type, location: place, modifiers: flags, window: self, time: e.time, number: NSApp.clickNumber) }
        switch SDEventKind(e.kind) {
        case SDEventMouseMove:
            if strip?.moved(to: CGPoint(x: e.x, y: e.y)) == true { NSApp.post(make(.mouseExited)); return true }
            let buttons = NSEvent.pressedMouseButtons
            let event = make(buttons & 1 != 0 ? .leftMouseDragged : buttons & 2 != 0 ? .rightMouseDragged : buttons & 4 != 0 ? .otherMouseDragged : .mouseMoved)
            NSApp.post(event)
        case SDEventMouseExit: strip?.left(); NSApp.post(make(.mouseExited))
        case SDEventMouseDown:
            NSApp.clickNumber += 1
            if strip?.pressed(at: CGPoint(x: e.x, y: e.y)) == true { return true }
            let event = make(e.button == 0 ? .leftMouseDown : e.button == 1 ? .rightMouseDown : .otherMouseDown)
            event.clickCount = Int(e.clicks); event.buttonNumber = Int(e.button)
            NSApp.post(event)
        case SDEventMouseUp:
            let event = make(e.button == 0 ? .leftMouseUp : e.button == 1 ? .rightMouseUp : .otherMouseUp)
            event.clickCount = Int(e.clicks); event.buttonNumber = Int(e.button)
            NSApp.post(event)
        case SDEventScroll:
            let event = make(.scrollWheel)
            // Shift turns a wheel sideways, as on macOS.
            let sideways = flags.contains(.shift) && e.dx == 0
            event.scrollingDeltaX = sideways ? e.dy : e.dx
            event.scrollingDeltaY = sideways ? 0 : e.dy
            event.hasPreciseScrollingDeltas = true
            NSApp.post(event)
        case SDEventMagnify: let event = make(.magnify); event.magnification = e.dy; NSApp.post(event)
        case SDEventKeyDown, SDEventKeyUp:
            let event = make(SDEventKind(e.kind) == SDEventKeyDown ? .keyDown : .keyUp)
            event.keyCode = KeyCodes.mac(scan: e.scan, isExtended: e.extended)
            event.charactersIgnoringModifiers = KeyCodes.character(key: e.key, scan: e.scan, isExtended: e.extended, isShifted: flags.contains(.shift))
            let typed = e.text.map { String(decodingCString: $0, as: UTF16.self) } ?? ""
            event.characters = typed.isEmpty ? event.charactersIgnoringModifiers : typed
            event.typed = typed
            event.isARepeat = e.repeats
            // Windows' own.
            if e.key == 0x73 || e.key == 0x20, flags == .option { return false }
            NSApp.post(event)
        case SDEventForeignKeyDown, SDEventForeignKeyUp:
            let event = make(SDEventKind(e.kind) == SDEventForeignKeyDown ? .keyDown : .keyUp)
            event.keyCode = KeyCodes.mac(scan: e.scan, isExtended: e.extended)
            event.charactersIgnoringModifiers = KeyCodes.character(key: e.key, scan: e.scan, isExtended: e.extended, isShifted: flags.contains(.shift))
            event.characters = event.charactersIgnoringModifiers
            event.isARepeat = e.repeats
            return NSApp.isTaken(event)
        case SDEventText:
            let event = make(.keyDown)
            event.typed = e.text.map { String(decodingCString: $0, as: UTF16.self) } ?? ""
            event.characters = event.typed; event.charactersIgnoringModifiers = event.typed; event.keyCode = 0xFFFF
            NSApp.post(event)
        case SDEventModifiers: NSApp.post(make(.flagsChanged))
        case SDEventResize:
            fitContent()
            let note = Notification(name: Self.didResizeNotification, object: self)
            delegate?.windowDidResize(note)
            NotificationCenter.default.post(note)
        case SDEventRender: render()
        case SDEventClose: performClose(nil)
        case SDEventFocus: NSApp.setKey(self)
        case SDEventBlur: if NSApp.keyWindow === self { NSApp.setKey(nil) }
        case SDEventScale: contentView?.scaleChanged(); invalidate()
        case SDEventAppActivate: NSApp.setActive(true)
        case SDEventAppDeactivate: NSApp.setActive(false)
        case SDEventAppearance: NSApp.appearanceChanged()
        case SDEventDrives: NSWorkspace.shared.drivesChanged()
        case SDEventDragOver, SDEventDragLeave, SDEventDrop:
            return drag(SDEventKind(e.kind), (e.text.map { String(decodingCString: $0, as: UTF16.self) } ?? "").split(separator: "\n").map { URL(filePath: String($0)) }, at: place)
        default: return false
        }
        return true
    }
    fileprivate func hit(_ p: CGPoint) -> Int32 {
        if sd != nil, let strip, p.y < strip.height { return strip.hit(p) }
        return 0
    }

    // MARK: Files dragged over it

    private weak var dropped: NSView?
    /// As if they came from Windows, for the tests. Whether they were taken.
    public func drop(_ files: [URL], at place: NSPoint) -> Bool {
        if drag(SDEventDragOver, files, at: place) { return drag(SDEventDrop, files, at: place) }
        _ = drag(SDEventDragLeave, files, at: place)
        return false
    }
    private func drag(_ kind: SDEventKind, _ files: [URL], at place: CGPoint) -> Bool {
        let info = DroppedFiles(location: place, files: files)
        if kind == SDEventDragLeave { dropped?.draggingExited(info); dropped = nil; return true }
        let view = contentView?.dropView(at: CGPoint(x: place.x, y: (contentView?.frame.height ?? 0) - place.y))
        var operation = NSDragOperation()
        if view !== dropped { dropped?.draggingExited(info); dropped = view; operation = view?.draggingEntered(info) ?? [] } else { operation = view?.draggingUpdated(info) ?? [] }
        guard kind == SDEventDrop else { return !operation.isEmpty }
        defer { view?.draggingEnded(info); dropped = nil }
        guard let view, !operation.isEmpty, view.prepareForDragOperation(info) else { return false }
        return view.performDragOperation(info)
    }
}

extension NSView {
    /// Whether a click gives it the keyboard: not for buttons.
    var takesFocusFromClicks: Bool { !(self is NSButton) }
    func scaleChanged() { needsDisplay = true; viewDidChangeBackingProperties(); subviews.forEach { $0.scaleChanged() } }
}

open class NSPanel: NSWindow {
    /// Above the app's windows: no button in the taskbar, and none to minimize it, since there would be no way back.
    public var isFloatingPanel = false { didSet {
        guard isFloatingPanel, !oldValue else { return }
        styleMask.remove(.miniaturizable)
        sd_window_float(sd)
    } }
    /// Never shown again. Not at once: it may be one of its own events that closes it.
    open override func close() { super.close(); Updates.after { [self] in destroy() } }
    open override func cancelOperation(_ sender: Any?) { if styleMask.contains(.closable) { performClose(sender) } }
}

@MainActor open class NSViewController: NSResponder {
    public var view: NSView = NSView(frame: .zero)
    public var preferredContentSize = CGSize.zero
}

private func windowEvent(_ user: UnsafeMutableRawPointer?, _ event: UnsafePointer<SDEvent>?) -> Bool {
    guard let user, let event else { return false }
    nonisolated(unsafe) let (pointer, e) = (user, event.pointee)
    return MainActor.assumeIsolated { Unmanaged<NSWindow>.fromOpaque(pointer).takeUnretainedValue().handle(e) }
}
private func windowHit(_ user: UnsafeMutableRawPointer?, _ x: Double, _ y: Double) -> Int32 {
    guard let user else { return 0 }
    nonisolated(unsafe) let pointer = user
    return MainActor.assumeIsolated { Unmanaged<NSWindow>.fromOpaque(pointer).takeUnretainedValue().hit(CGPoint(x: x, y: y)) }
}
