import Foundation
import SDPlatform

/// What is at the top of the boxes: its content in the middle of it.
final class RootBox: Box {
    override func measure(_ p: Proposal) -> CGSize { var s = CGSize.zero; for child in children { let c = child.fit(p); s = CGSize(width: max(s.width, c.width), height: max(s.height, c.height)) }; return s }
    /// The size of the host, whatever is in it.
    var whole = CGSize.zero
    override func arrange(_ p: Proposal) { for child in children { child.place(Alignment.center.place(child.fit(p), in: whole), p) } }
}

/// A view of AppKit with views of SwiftUI in it.
@MainActor open class HostView: NSView {
    private(set) var root: RootBox!
    private var element: Element?
    /// Gives the element its view again, in that environment.
    private var refresh: ((EnvironmentValues) -> Void)?
    private var given = EnvironmentValues()
    /// The element it's in, for what a window over another one shows.
    weak var parentElement: Element?
    var everyFrame: [ObjectIdentifier: () -> Bool] = [:]
    private var movers: [ObjectIdentifier: any Animating] = [:]
    var watchers: [ObjectIdentifier: any Watching] = [:]
    var hovers: [ObjectIdentifier: HoverBox] = [:]
    fileprivate var views: [ObjectIdentifier: ViewBox] = [:]
    /// Pressed with the keyboard: buttons with a shortcut.
    var shortcuts: [ObjectIdentifier: (KeyboardShortcut, () -> Void)] = [:]
    var laidOut: () -> Void = {}
    private var areViewsToPlace = false

    public override init(frame: NSRect) {
        super.init(frame: frame)
        root = RootBox(self)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }
    public required init?(coder: NSCoder) { fatalError() }
    open override var isFlipped: Bool { true }

    // MARK: Content

    private func whole(_ env: EnvironmentValues) -> EnvironmentValues {
        var env = env
        env.colorScheme = effectiveAppearance.isDark ? .dark : .light
        env.displayScale = window?.backingScaleFactor ?? 1
        return env
    }
    /// Shows it, or gives the one it shows its new values.
    func show<V: View>(_ view: V, env: EnvironmentValues) {
        given = env
        if let known = element as? ViewElement<V> { known.update(view, whole(env)) } else {
            element?.unmount()
            let made = V._make(view, in: ElementContext(parent: parentElement, env: whole(env), host: self))
            element = made
            root.setChildren(made.boxes)
        }
        refresh = { [weak self] env in guard let element = self?.element as? ViewElement<V> else { return }; element.update(element.view, env) }
    }
    func clear() { element?.unmount(); element = nil; refresh = nil; root.setChildren([]) }
    func boxesChanged() { if let element { root.setChildren(element.boxes) } }
    /// Whether what it shows goes up to the top of the window, under its buttons.
    var ignoresTop = false
    func boxesNeedLayout() { if !needsLayout { needsLayout = true } }
    func invalidate() { window?.invalidate() }
    func viewsMoved() { areViewsToPlace = true; window?.wake() }
    private var changes: [ObjectIdentifier: Box] = [:]
    func changed(_ box: Box) {
        guard let window, !window.isWhole else { return }
        if changes[ObjectIdentifier(box)] == nil {
            guard changes.count < 60 else { return window.invalidate() }
            changes[ObjectIdentifier(box)] = box
            window.invalidate(area: box.paintedInHost.flatMap(shownArea(of:)))
        }
        window.wake()
    }
    /// Once all is in its place: where those that have changed are.
    func tellChanges() {
        guard !changes.isEmpty else { return }
        let boxes = changes.values
        changes = [:]
        guard let window, !window.isWhole else { return }
        for box in boxes { window.invalidate(area: box.paintedInHost.flatMap(shownArea(of:))) }
    }
    private var lastScheme: ColorScheme?, lastScale: CGFloat = 0
    private func environmentChanged() {
        let scheme: ColorScheme = effectiveAppearance.isDark ? .dark : .light, scale = window?.backingScaleFactor ?? 1
        guard scheme != lastScheme || scale != lastScale else { return }
        lastScheme = scheme; lastScale = scale
        refresh?(whole(given))
        invalidate()
    }
    open override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); environmentChanged() }
    open override func viewDidChangeBackingProperties() { environmentChanged() }
    open override func viewWillMove(toWindow new: NSWindow?) { window?.hosts(self, false); super.viewWillMove(toWindow: new) }
    open override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if let window { window.hosts(self, true); environmentChanged() } }

    // MARK: Layout

    func fit(_ p: Proposal) -> CGSize { Updates.flush(); return root.fit(p) }
    open override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); needsLayout = true }
    open override func layout() {
        needsLayout = false
        root.whole = bounds.size
        root.invalidatePlace()
        root.place(.zero, Proposal(bounds.size))
        placeViews()
        for watcher in Array(watchers.values) where watcher.isShown { watcher.laidOut() }
        laidOut()
    }
    private func placeViews() {
        areViewsToPlace = false
        for box in views.values {
            let isShown = box.isShown
            if box.view.isHidden == isShown { box.view.isHidden = !isShown }
            guard isShown else { continue }
            let f = box.frameInHost
            if abs(f.minX - box.view.frame.minX) > 0.001 || abs(f.minY - box.view.frame.minY) > 0.001 || abs(f.width - box.view.frame.width) > 0.001 || abs(f.height - box.view.frame.height) > 0.001 { box.view.frame = f }
        }
    }
    /// What moves goes on, before a picture. Whether something still does.
    func nextFrame() -> Bool {
        var goesOn = false
        for (id, mover) in movers { mover.repaint(); if mover.tick() { goesOn = true } else { movers[id] = nil } }
        for act in Array(everyFrame.values) where act() { goesOn = true }
        if areViewsToPlace, !needsLayout { placeViews() }
        return goesOn
    }
    func move(_ box: any Animating) { movers[ObjectIdentifier(box)] = box; window?.wake() }
    func forgetMover(_ box: Box) { movers[ObjectIdentifier(box)] = nil }

    // MARK: Drawing

    override func renderContent(in context: CGContext) {
        super.renderContent(in: context)
        effectiveAppearance.performAsCurrentDrawingAppearance { root.paintPlaced(in: context) }
    }
    override func drawAll(into context: CGContext) {
        layoutSubtreeIfNeeded()
        effectiveAppearance.performAsCurrentDrawingAppearance { root.paintPlaced(in: context) }
        for view in subviews where !view.isHidden && !views.values.contains(where: { $0.view === view }) { context.saveGState(); context.translateBy(x: view.topLeft.x, y: view.topLeft.y); view.drawAll(into: context); context.restoreGState() }
    }
    /// They're painted with the boxes they're in.
    override func renderSubviews(in context: CGContext) { for view in subviews where !views.values.contains(where: { $0.view === view }) { view.renderPlaced(in: context) } }

    // MARK: Mouse

    private func place(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
    private func path(at p: CGPoint) -> [Box] { root.hit(p).map { Array($0.ancestors) } ?? [] }
    open override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        let p = superview.map { convert(point, from: $0) } ?? point
        guard bounds.contains(p), let box = root.hit(p) else { return nil }
        return (box as? ViewBox).map { $0.view.hitTest(p) ?? self } ?? self
    }
    open override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var active: [Recognizer] = []
    private var isClaimed = false
    private func give(_ step: (Recognizer) -> Bool) {
        for recognizer in active {
            guard active.contains(where: { $0 === recognizer }), step(recognizer), !isClaimed, !recognizer.isSimultaneous else { continue }
            isClaimed = true
            let others = active.filter { $0 !== recognizer && !$0.isSimultaneous }
            active.removeAll { other in others.contains { $0 === other } }
            others.forEach { $0.cancel() }
        }
    }
    open override func mouseDown(with event: NSEvent) {
        let p = place(event)
        active.forEach { $0.cancel() }
        isClaimed = false
        active = path(at: p).flatMap { $0.recognizers(at: $0.fromHost(p)) }
        guard !active.isEmpty else { return super.mouseDown(with: event) }
        give { $0.down(p, event) }
    }
    open override func mouseDragged(with event: NSEvent) { let p = place(event); give { $0.moved(p, event) } }
    open override func mouseUp(with event: NSEvent) {
        let p = place(event)
        give { $0.up(p, event) }
        active = []
        follow(event)
    }
    open override func rightMouseDown(with event: NSEvent) {
        let p = place(event)
        for box in path(at: p) { if let box = box as? any MenuOwner, let menu = box.contextMenu(at: p) { NSMenu.popUpContextMenu(menu, with: event, for: self); return } }
        super.rightMouseDown(with: event)
    }
    open override func scrollWheel(with event: NSEvent) {
        for box in path(at: place(event)) { if let box = box as? any Scrolling, box.scroll(CGPoint(x: -event.scrollingDeltaX, y: -event.scrollingDeltaY)) { return } }
        super.scrollWheel(with: event)
    }

    private func follow(_ event: NSEvent?) {
        let p = event.map(place), hit = p.flatMap(root.hit)
        for box in Array(hovers.values) { box.follow(p.flatMap { box.isUnder($0, hit: hit) ? $0 : nil }) }
        invalidateHoveredThumbs(p)
    }
    private func invalidateHoveredThumbs(_ p: CGPoint?) { mouse = p }
    /// Where the mouse is, nil when it's elsewhere.
    private(set) var mouse: CGPoint? { didSet { if mouse != oldValue { for box in thumbed.values { box.mouseMoved(from: oldValue) } } } }
    var thumbed: [ObjectIdentifier: ScrollBox] = [:]
    open override func mouseMoved(with event: NSEvent) { follow(event) }
    open override func mouseEntered(with event: NSEvent) { follow(event) }
    open override func mouseExited(with event: NSEvent) { follow(nil) }

    override func cursor(at point: CGPoint) -> NSCursor? { path(at: point).lazy.compactMap { $0.cursor(at: $0.fromHost(point)) }.first }
    override func tooltip(at point: CGPoint) -> (text: String, area: CGRect)? {
        for box in path(at: point) { if let help = box as? HelpBox, !help.text.isEmpty { return (help.text, help.frameInHost) } }
        return super.tooltip(at: point)
    }

    // MARK: Keyboard

    open override func performKeyEquivalent(with event: NSEvent) -> Bool {
        for (shortcut, action) in shortcuts.values where shortcut.matches(event) { action(); return true }
        return super.performKeyEquivalent(with: event)
    }
    /// Esc, when no field took it: the innermost of those that wait for it, then what closes the window.
    var exits: [ObjectIdentifier: (ExitBox, @MainActor () -> Void)] = [:]
    var close: (() -> Void)?
    open override func cancelOperation(_ sender: Any?) {
        if let last = exits.values.filter({ $0.0.isShown }).max(by: { $0.0.ancestors.reduce(0) { n, _ in n + 1 } < $1.0.ancestors.reduce(0) { n, _ in n + 1 } }) { last.1() } else if let close { close() } else { super.cancelOperation(sender) }
    }
}
extension Box {
    /// Whether it's in the host, and none of those it's in hides it.
    var isShown: Bool {
        var box = self
        while let above = box.parent { if above.hides(box) { return false }; box = above }
        return box === host.root
    }
    /// It's to be placed again, with the sizes known.
    func invalidatePlace() { unplace() }
    /// Whether the mouse, at that place of the host, is on it and not on something over it.
    func isUnder(_ p: CGPoint, hit: Box?) -> Bool {
        guard isShown, bounds.contains(fromHost(p)) else { return false }
        for box in ancestors { if let clip = box as? any Clipping, !clip.lets(box.fromHost(p)) { return false } }
        guard let hit else { return true }
        let mine = Array(ancestors), its = Array(hit.ancestors)
        if its.contains(where: { $0 === self }) || mine.contains(where: { $0 === hit }) { return true }
        guard let common = mine.first(where: { box in its.contains { $0 === box } }), let a = mine.last(where: { $0.parent === common }) ?? mine.first(where: { $0.parent === common }), let b = its.first(where: { $0.parent === common }) else { return true }
        return !common.paints(b, over: a)
    }
}
@MainActor protocol MenuOwner: Box { func contextMenu(at p: CGPoint) -> NSMenu? }
@MainActor protocol Scrolling: Box { /// Whether it could.
    func scroll(_ delta: CGPoint) -> Bool }
/// Shows only a part of what is in it.
@MainActor protocol Clipping: Box { func lets(_ p: CGPoint) -> Bool }

open class NSHostingView<Content: View>: HostView {
    public struct SizingOptions: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
        public static var minSize: Self { Self(rawValue: 1) }
        public static var intrinsicContentSize: Self { Self(rawValue: 2) }
        public static var maxSize: Self { Self(rawValue: 4) }
        public static var standardBounds: Self { [.minSize, .intrinsicContentSize, .maxSize] }
    }
    public var rootView: Content { didSet { show(rootView, env: EnvironmentValues()) } }
    public var sizingOptions = SizingOptions.standardBounds
    /// Its content always has all of it.
    public var safeAreaRegions = SafeAreaRegions.all
    public required init(rootView: Content) { self.rootView = rootView; super.init(frame: .zero); show(rootView, env: EnvironmentValues()) }
    public required init?(coder: NSCoder) { fatalError() }
    open override var intrinsicContentSize: NSSize { sizingOptions.contains(.intrinsicContentSize) ? fit(.ideal) : super.intrinsicContentSize }
    open override var fittingSize: NSSize { fit(.ideal) }
    /// A window isn't smaller than what it's for.
    open override func layout() {
        super.layout()
        guard sizingOptions.contains(.minSize), let window, window.contentView === self else { return }
        Updates.after { [weak self, weak window] in
            guard let self, let window, window.sd != nil, window.contentView === self else { return }
            let least = fit(.least), size = CGSize(width: least.width.rounded(.up), height: least.height.rounded(.up))
            if window.contentMinSize != size { window.contentMinSize = size }
        }
    }
}

// MARK: Views of AppKit

/// A view of AppKit among the boxes. It's in the host, and painted here.
final class ViewBox: Box {
    let view: NSView
    var sizing: (Proposal) -> CGSize? = { _ in nil }
    var onRemoval: () -> Void = {}
    var isEnabled = true
    init(_ host: HostView, _ view: NSView) {
        self.view = view
        super.init(host)
        host.views[ObjectIdentifier(self)] = self
        host.addSubview(view)
    }
    override func measure(_ p: Proposal) -> CGSize {
        if let own = sizing(p) { return own }
        let own = view.intrinsicContentSize
        func one(_ own: CGFloat, _ p: CGFloat?, _ axis: NSLayoutConstraint.Orientation) -> CGFloat {
            guard own >= 0 else { return p ?? 10 }
            // Held to its own size, unless it said that it may be larger or smaller.
            let grows = (view.hugging[axis]?.rawValue ?? (axis == .horizontal ? 250 : 750)) < 700, shrinks = (view.resistance[axis]?.rawValue ?? 750) < 700
            guard let p else { return own }
            return p > own ? (grows ? p : own) : (shrinks ? p : own)
        }
        return CGSize(width: one(own.width, p.width, .horizontal), height: one(own.height, p.height, .vertical))
    }
    override func shows(_ p: CGPoint) -> Bool { bounds.contains(p) }
    override func hit(_ p: CGPoint) -> Box? { bounds.contains(p) && !view.isHidden && view.hitTest(toHost(p)) != nil ? self : nil }
    override func paint(in context: CGContext) { view.render(in: context) }
    override func removed() { guard host.views.removeValue(forKey: ObjectIdentifier(self)) != nil else { return }; view.removeFromSuperview(); onRemoval() }
}

@MainActor public struct NSViewRepresentableContext<Representable: NSViewRepresentable> {
    public let coordinator: Representable.Coordinator
    public let environment: EnvironmentValues
    public let transaction: Transaction
}
@MainActor @preconcurrency public protocol NSViewRepresentable: View where Body == Never {
    associatedtype NSViewType: NSView
    associatedtype Coordinator = Void
    typealias Context = NSViewRepresentableContext<Self>
    func makeNSView(context: Context) -> NSViewType
    func updateNSView(_ nsView: NSViewType, context: Context)
    func makeCoordinator() -> Coordinator
    static func dismantleNSView(_ nsView: NSViewType, coordinator: Coordinator)
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSViewType, context: Context) -> CGSize?
}
extension NSViewRepresentable {
    public var body: Never { fatalError() }
    public static func dismantleNSView(_ nsView: NSViewType, coordinator: Coordinator) {}
    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSViewType, context: Context) -> CGSize? { nil }
    public static func _make(_ view: Self, in context: ElementContext) -> ViewElement<Self> { RepresentedElement(view, context) }
}
extension NSViewRepresentable where Coordinator == Void { public func makeCoordinator() {} }

final class RepresentedElement<V: NSViewRepresentable>: ViewElement<V> {
    private let links = Links(V.self)
    private var coordinator: V.Coordinator!
    private var box: ViewBox!
    private var shown: V.NSViewType!
    override init(_ view: V, _ context: ElementContext) {
        super.init(view, context)
        links.connect(&self.view, self)
        coordinator = self.view.makeCoordinator()
        let made = self.view.makeNSView(context: self.now)
        shown = made
        box = ViewBox(host, made)
        box.sizing = { [unowned self] p in self.view.sizeThatFits(ProposedViewSize(p), nsView: made, context: now) }
        box.onRemoval = { [coordinator] in V.dismantleNSView(made, coordinator: coordinator!) }
        apply()
    }
    private var now: V.Context { .init(coordinator: coordinator, environment: env, transaction: Transaction.current) }
    override var boxes: [Box] { box.map { [$0] } ?? [] }
    private func apply() {
        if let control = shown as? NSControl, !env.isEnabled || !box.isEnabled { control.isEnabled = env.isEnabled; box.isEnabled = env.isEnabled }
        tracked { view.updateNSView(shown, context: now) }
        box.invalidate()
    }
    override func rebuild() { isDirty = false; links.connect(&view, self); apply() }
    override func update(_ new: V, _ env: EnvironmentValues) {
        let isNewEnvironment = !self.env.isSame(as: env)
        self.env = env
        let readsNew = isNewEnvironment
        guard isDirty || readsNew || !Same.of(view, new) else { return }
        view = new
        if isNewEnvironment { _ = links.environmentChanged(env) }
        rebuild()
    }
    override func unmount() { super.unmount(); links.removed(); box.removed() }
}
