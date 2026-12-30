import Foundation
import SDPlatform

// What opens over a window: popovers, sheets, alerts.

/// Made as it's shown, so that it follows the models it reads.
struct Later<Content: View>: View { let make: () -> Content; var body: Content { make() } }

enum PresentationKind: Equatable { case popover(Edge), sheet, dialog }
struct Presenting<Content: View, Shown: View>: PrimitiveView {
    let content: Content, isShown: Bool, kind: PresentationKind, close: @MainActor () -> Void, shown: () -> Shown
    func makeElement(_ context: ElementContext) -> ViewElement<Self> { PresentingElement(self, context) }
}
final class PresentingElement<Content: View, Shown: View>: ViewElement<Presenting<Content, Shown>> {
    private var child: ViewElement<Content>!, open: PresentedWindow?
    override init(_ view: Presenting<Content, Shown>, _ context: ElementContext) {
        super.init(view, context)
        child = Content._make(view.content, in: self.context(inner))
        follow()
    }
    /// A toggle in the dialog is only for the first one under it.
    private var inner: EnvironmentValues { guard view.kind == .dialog, env.suppression != nil else { return env }; var e = env; e.suppression = nil; return e }
    override var boxes: [Box] { child?.boxes ?? [] }
    override func update(_ new: Presenting<Content, Shown>, _ env: EnvironmentValues) { super.update(new, env); child.update(new.content, inner); follow() }
    private func follow() {
        if view.isShown, open == nil { Updates.after { [weak self] in self?.present() } } else if !view.isShown, let window = open { open = nil; Updates.after { window.close() } } else if let open { open.host.show(view.shown(), env: outside(open)) }
    }
    private func outside(_ window: PresentedWindow) -> EnvironmentValues {
        var e = env
        e.isMenu = false; e.isForm = false; e.hidesLabels = false; e.rowMode = .none; e.shortcut = nil; e.submit = nil; e.exitCommand = nil; e.closing = nil; e.isEnabled = true
        e.backgroundProminence = .standard; e.foregroundBase = nil; e.foreground = nil; e.font = nil; e.fontChanges = .init(); e.lineLimit = nil; e.multilineTextAlignment = .leading
        if view.kind == .dialog { e.buttonStyle = nil; e.controlSize = .regular; e.textFieldStyle = .automatic; let close = view.close; e.closing = { close() }; e.submit = { [weak window] in window?.host.confirm() } }
        let close = view.close
        e.dismiss = DismissAction { close() }
        return e
    }
    private func present() {
        guard isMounted, view.isShown, open == nil else { return }
        guard let owner = host.window, owner.sd != nil else { return }
        // One after the other.
        if case .popover = view.kind {} else if owner.attachedSheet != nil { owner.afterSheet.append { [weak self] in self?.present() }; return }
        let window = PresentedWindow(view.kind, owner: owner)
        open = window
        window.anchor = { [weak self] in self?.boxes.first.map { ($0.host, $0.frameInHost) } }
        window.wantsToClose = { [weak self] in self?.view.close() }
        window.host.parentElement = self
        window.host.show(view.shown(), env: outside(window))
        window.show()
    }
    override func unmount() { super.unmount(); child.unmount(); if let window = open { open = nil; Updates.after { window.close() } } }
}

/// The host of what is shown over a window.
final class PresentedHost: HostView {
    var isDialog = false
    private var buttons: ActionsBox? { root.first(ActionsBox.self) }
    /// Return.
    func confirm() { buttons?.main?.action() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if isDialog, event.type == .keyDown, !(window?.firstResponder is NSText) {
            if event.keyCode == 0x24 || event.keyCode == 0x4C { confirm(); return true }
        }
        return super.performKeyEquivalent(with: event)
    }
}
@MainActor final class PresentedWindow {
    let kind: PresentationKind, window: NSWindow, host = PresentedHost(frame: .zero)
    private weak var owner: NSWindow?
    var anchor: () -> (NSView, CGRect)? = { nil }, wantsToClose: () -> Void = {}
    private var monitor: Any?, observer: (any NSObjectProtocol)?, isPlacing = false

    init(_ kind: PresentationKind, owner: NSWindow) {
        self.kind = kind
        self.owner = owner
        if case .popover = kind { window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: .borderless, kind: .popover, owner: owner) } else { window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: .borderless, kind: .dialog, owner: owner) }
        window.appearance = owner.appearance
        window.contentView = host
        host.isDialog = kind == .dialog
    }
    func show() {
        guard let owner else { return }
        host.close = { [weak self] in
            guard let self else { return }
            // In an alert, Esc is its Cancel.
            if kind == .dialog, let cancel = host.root.first(ActionsBox.self)?.cancel { cancel.action() } else if kind != .sheet { wantsToClose() }
        }
        fit()
        host.laidOut = { [weak self] in Updates.after { self?.fit() } }
        guard case .popover = kind else { owner.show(sheet: window); focusFirst(); return }
        window.makeKeyAndOrderFront(nil)
        focusFirst()
        // A click elsewhere closes it, but on what opened it, which does it by itself.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated { if let self, let place = event.window, !self.has(place), !self.isOnAnchor(event) { self.wantsToClose() } }
            return event
        }
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: nil) { [weak self] _ in
            // Once another one has the keyboard.
            Task { @MainActor in
                guard let self, self.observer != nil else { return }
                let now = NSApp.keyWindow
                if now == nil ? !NSApp.isActive : !self.has(now!) && !self.isMouseOnAnchor { self.wantsToClose() }
            }
        }
    }
    /// It, or one opened from it.
    private func has(_ other: NSWindow) -> Bool { sequence(first: other, next: { $0.sheetParent ?? $0.parent }).contains { $0 === window } }
    private func isOnAnchor(_ event: NSEvent) -> Bool { guard let (host, rect) = anchor(), event.window === host.window else { return false }; return rect.contains(host.convert(event.locationInWindow, from: nil)) }
    private var isMouseOnAnchor: Bool { guard let (host, rect) = anchor(), let place = host.window?.mouseLocationOutsideOfEventStream else { return false }; return rect.contains(host.convert(place, from: nil)) }
    private func focusFirst() { if kind == .dialog, let field = host.root.first(where: { ($0 as? ViewBox)?.view is NSTextField }) as? ViewBox { window.makeFirstResponder(field.view) } }

    /// As large as what is in it.
    private func fit() {
        guard !isPlacing, window.sd != nil, let owner, owner.sd != nil else { return }
        isPlacing = true
        defer { isPlacing = false }
        let ideal = host.fit(.ideal), size = CGSize(width: ideal.width.rounded(.up), height: ideal.height.rounded(.up)), screen = CGRect(sd_screen_frame(owner.sd)).insetBy(dx: 6, dy: 6)
        var frame = CGRect(origin: .zero, size: CGSize(width: min(size.width, screen.width), height: min(size.height, screen.height)))
        let now = CGRect(sd_window_frame(window.sd))
        if case .popover(let edge) = kind, let (from, rect) = anchor(), let above = from.window {
            let corners = (from.toRoot(rect.origin), from.toRoot(CGPoint(x: rect.minX, y: rect.maxY))), o = corners.0.y < corners.1.y ? corners.0 : corners.1, w = CGRect(sd_window_frame(above.sd)), a = CGRect(x: w.minX + o.x, y: w.minY + above.stripHeight + o.y, width: rect.width, height: rect.height), gap: CGFloat = 6
            var edge = edge
            // On the other side when there's no room.
            switch edge {
            case .bottom: if a.maxY + gap + frame.height > screen.maxY, a.minY - gap - frame.height >= screen.minY { edge = .top }
            case .top: if a.minY - gap - frame.height < screen.minY, a.maxY + gap + frame.height <= screen.maxY { edge = .bottom }
            case .trailing: if a.maxX + gap + frame.width > screen.maxX, a.minX - gap - frame.width >= screen.minX { edge = .leading }
            case .leading: if a.minX - gap - frame.width < screen.minX, a.maxX + gap + frame.width <= screen.maxX { edge = .trailing }
            }
            switch edge {
            case .bottom: frame.origin = CGPoint(x: a.midX - frame.width / 2, y: a.maxY + gap)
            case .top: frame.origin = CGPoint(x: a.midX - frame.width / 2, y: a.minY - gap - frame.height)
            case .trailing: frame.origin = CGPoint(x: a.maxX + gap, y: a.midY - frame.height / 2)
            case .leading: frame.origin = CGPoint(x: a.minX - gap - frame.width, y: a.midY - frame.height / 2)
            }
        } else {
            let w = CGRect(sd_window_frame(owner.sd))
            frame.origin = CGPoint(x: w.midX - frame.width / 2, y: w.midY - frame.height / 2)
        }
        frame.origin = CGPoint(x: min(max(frame.minX, screen.minX), screen.maxX - frame.width), y: min(max(frame.minY, screen.minY), screen.maxY - frame.height))
        if abs(now.width - frame.width) > 0.6 || abs(now.height - frame.height) > 0.6 || abs(now.minX - frame.minX) > 0.6 || abs(now.minY - frame.minY) > 0.6 { sd_window_set_frame(window.sd, frame.sd) }
    }
    func close() {
        monitor.map(NSEvent.removeMonitor); monitor = nil
        observer.map(NotificationCenter.default.removeObserver); observer = nil
        host.laidOut = {}
        host.clear()
        guard window.sd != nil else { return }
        if case .popover = kind { let hadKeyboard = window.isKeyWindow; if hadKeyboard, let owner, owner.sd != nil { owner.makeKey() }; window.orderOut(nil); window.destroy() } else { owner?.end(sheet: window) }
    }
}

/// What a view of AppKit opens beside a part of it: `NSHostingController`'s view, in the same window as `popover`'s.
@MainActor public final class NSPopover: NSResponder {
    public enum Behavior: Int, Sendable { case applicationDefined, transient, semitransient }
    /// Always closed by a click elsewhere.
    public var behavior = Behavior.applicationDefined
    public var contentViewController: NSViewController?
    private var open: PresentedWindow?
    public var isShown: Bool { open != nil }

    public func show(relativeTo rect: NSRect, of view: NSView, preferredEdge: NSRectEdge) {
        guard open == nil, let owner = view.window, owner.sd != nil, let content = contentViewController as? any PopoverContent else { return }
        let window = PresentedWindow(.popover(preferredEdge), owner: owner)
        open = window
        window.anchor = { [weak view] in view.map { ($0, rect) } }
        // Kept while it's open, as the Mac does.
        window.wantsToClose = { self.close() }
        var env = EnvironmentValues()
        env.dismiss = DismissAction { [weak self] in self?.close() }
        content.show(in: window.host, env)
        window.show()
    }
    public func close() {
        guard let window = open else { return }
        open = nil
        Updates.after { window.wantsToClose = {}; window.close() }
    }
}
@MainActor private protocol PopoverContent { func show(in host: HostView, _ env: EnvironmentValues) }
@MainActor public final class NSHostingController<Content: View>: NSViewController, PopoverContent {
    public let rootView: Content
    public init(rootView: Content) { self.rootView = rootView; super.init() }
    public required init?(coder: NSCoder) { fatalError() }
    fileprivate func show(in host: HostView, _ env: EnvironmentValues) { host.show(rootView, env: env) }
}

struct Popovered<Content: View, P: View>: View {
    let content: Content, isPresented: Binding<Bool>, edge: Edge, popover: () -> P
    var body: some View { Presenting(content: content, isShown: isPresented.wrappedValue, kind: .popover(edge), close: { isPresented.wrappedValue = false }) { Later(make: popover) } }
}
struct Sheeted<Content: View, Item: Identifiable, S: View>: View {
    let content: Content, item: Binding<Item?>, sheet: (Item) -> S
    var body: some View {
        let now = item.wrappedValue
        Presenting(content: content, isShown: now != nil, kind: .sheet, close: { item.wrappedValue = nil }) { now.map { shown in Later { sheet(shown) }.id(shown.id) } }
    }
}
struct SheetItem: Identifiable { let id = 0 }

// MARK: Alerts

struct SuppressionKey: EnvironmentKey { static var defaultValue: (title: Text, isOn: Binding<Bool>)? { nil } }
extension EnvironmentValues { var suppression: (title: Text, isOn: Binding<Bool>)? { get { self[SuppressionKey.self] } set { self[SuppressionKey.self] = newValue } } }

/// The buttons of an alert, side by side when two fit, and the fields over them. The last one is only there when the others aren't enough.
final class ActionsBox: Box {
    var needsCancel = false, tint: Fill?
    private var buttons: [PressBox] = []
    private func button(_ box: Box) -> PressBox? { box.first(PressBox.self) }
    override func hides(_ child: Box) -> Bool { child === children.last && !needsLast }
    private var needsLast: Bool { let own = children.dropLast().compactMap(button); return needsCancel ? !own.contains { $0.role == .cancel } : own.isEmpty }
    private var shown: [Box] { needsLast ? children : children.dropLast() }
    var cancel: PressBox? { let all = shown.compactMap(button); return all.first { $0.role == .cancel } ?? (all.count == 1 ? all[0] : nil) }
    var main: PressBox? { shown.compactMap(button).first { $0.role != .cancel && $0.role != .destructive } ?? (shown.compactMap(button).count == 1 ? cancel : nil) }
    private func rows(_ width: CGFloat) -> [[Box]] {
        let fields = shown.filter { button($0) == nil }.map { [$0] }, all = shown.filter { button($0) != nil }
        let last = all.filter { button($0)?.role == .cancel }, first = all.filter { button($0)?.role != .cancel }
        if all.count == 2, all.allSatisfy({ $0.fit(.ideal).width <= (width - 8) / 2 }) { return fields + [last + first.reversed()] }
        return fields + (first + last).map { [$0] }
    }
    private func height(_ row: [Box], _ width: CGFloat) -> CGFloat { row.map { $0.fit(Proposal(width: (width - 8 * CGFloat(row.count - 1)) / CGFloat(row.count))).height }.max() ?? 0 }
    override func measure(_ p: Proposal) -> CGSize { let w = p.width ?? 260, all = rows(w); return CGSize(width: w, height: all.reduce(0) { $0 + height($1, w) } + 8 * CGFloat(max(0, all.count - 1))) }
    override func arrange(_ p: Proposal) {
        var y: CGFloat = 0
        for row in rows(size.width) {
            let w = (size.width - 8 * CGFloat(row.count - 1)) / CGFloat(row.count), h = height(row, size.width)
            for (i, box) in row.enumerated() { box.place(CGPoint(x: CGFloat(i) * (w + 8), y: y), Proposal(width: w, height: h)) }
            y += h + 8
        }
    }
    override func paint(in context: CGContext) {
        let main = main
        for box in shown {
            guard let press = button(box) else { box.paintPlaced(in: context); continue }
            var path = PathElements()
            path.rounded(CGRect(origin: box.origin, size: box.size), (6, 6, 6, 6))
            let isMain = press === main
            context.fill(path, evenOdd: false, color: isMain ? (tint ?? Fill(.accentColor)).sd : NSColor.labelColor.withAlphaComponent(0.1).resolved())
            if isMain { NSAppearance.dark.performAsCurrentDrawingAppearance { box.paintPlaced(in: context) } } else { box.paintPlaced(in: context) }
        }
    }
    override func hit(_ p: CGPoint) -> Box? { for box in shown { if let found = box.hit(box.inward(p)) { return found } }; return nil }
}
struct Actions<Inside: View>: ContainerView {
    let inside: Inside, needsCancel: Bool
    func makeBox(_ host: HostView) -> ActionsBox { ActionsBox(host) }
    func update(_ box: ActionsBox, _ env: EnvironmentValues) { box.needsCancel = needsCancel; box.tint = env.tint; box.repaint() }
}
struct DialogButtonStyle: ButtonStyle {
    nonisolated init() {}
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(configuration.role == .destructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary)).lineLimit(1)
            .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 28)
            .overlay { if configuration.isPressed { RoundedRectangle(cornerRadius: 6).fill(.primary.opacity(0.15)) } }
            .contentShape(.rect)
    }
}
struct AlertView<A: View, M: View>: View {
    let title: Text, message: M, actions: A, isConfirmation: Bool
    @Environment(\.suppression) private var suppression
    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage ?? NSImage(size: .zero)).resizable().frame(width: 52, height: 52)
            title.font(.system(size: 13, weight: .bold)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            message.font(.system(size: 11)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            // The box to tick is a button too: that one doesn't close the dialog.
            if let suppression { Toggle(isOn: suppression.isOn) { suppression.title }.font(.system(size: 11)).environment(\.closing, nil) }
            Actions(inside: AlertActions(actions: actions, isConfirmation: isConfirmation), needsCancel: isConfirmation).padding(.top, 4)
        }
        .frame(width: 260)
        .padding(18)
        .buttonStyle(DialogButtonStyle())
    }
}
struct AlertActions<A: View>: View {
    let actions: A, isConfirmation: Bool
    var body: some View { actions; Button(isConfirmation ? "Cancel" : "OK", role: isConfirmation ? .cancel : nil) {} }
}
struct Alerted<Content: View, A: View, M: View>: View {
    let content: Content, title: Text, isPresented: Binding<Bool>, actions: A, message: M, isConfirmation: Bool
    var body: some View { Presenting(content: content, isShown: isPresented.wrappedValue, kind: .dialog, close: { isPresented.wrappedValue = false }) { AlertView(title: title, message: message, actions: actions, isConfirmation: isConfirmation) } }
}
extension View {
    public func popover<P: View>(isPresented: Binding<Bool>, arrowEdge: Edge = .top, @ViewBuilder content: @escaping () -> P) -> some View { Popovered(content: self, isPresented: isPresented, edge: arrowEdge, popover: content) }
    public func sheet<Item: Identifiable, S: View>(item: Binding<Item?>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping (Item) -> S) -> some View { Sheeted(content: self, item: item, sheet: content) }
    public func sheet<S: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> S) -> some View {
        Sheeted(content: self, item: Binding { isPresented.wrappedValue ? SheetItem() : nil } set: { isPresented.wrappedValue = $0 != nil }) { _ in content() }
    }

    public func alert<A: View>(_ title: LocalizedStringKey, isPresented: Binding<Bool>, @ViewBuilder actions: () -> A) -> some View { Alerted(content: self, title: Text(title), isPresented: isPresented, actions: actions(), message: EmptyView(), isConfirmation: false) }
    public func alert<A: View, M: View>(_ title: LocalizedStringKey, isPresented: Binding<Bool>, @ViewBuilder actions: () -> A, @ViewBuilder message: () -> M) -> some View { Alerted(content: self, title: Text(title), isPresented: isPresented, actions: actions(), message: message(), isConfirmation: false) }
    @_disfavoredOverload public func alert<S: StringProtocol, A: View>(_ title: S, isPresented: Binding<Bool>, @ViewBuilder actions: () -> A) -> some View { Alerted(content: self, title: Text(title), isPresented: isPresented, actions: actions(), message: EmptyView(), isConfirmation: false) }
    @_disfavoredOverload public func alert<S: StringProtocol, A: View, M: View>(_ title: S, isPresented: Binding<Bool>, @ViewBuilder actions: () -> A, @ViewBuilder message: () -> M) -> some View { Alerted(content: self, title: Text(title), isPresented: isPresented, actions: actions(), message: message(), isConfirmation: false) }
    public func alert<T, A: View, M: View>(_ title: LocalizedStringKey, isPresented: Binding<Bool>, presenting data: T?, @ViewBuilder actions: (T) -> A, @ViewBuilder message: (T) -> M) -> some View { Alerted(content: self, title: Text(title), isPresented: isPresented, actions: data.map(actions), message: data.map(message), isConfirmation: false) }
    public func alert<T, A: View>(_ title: LocalizedStringKey, isPresented: Binding<Bool>, presenting data: T?, @ViewBuilder actions: (T) -> A) -> some View { alert(title, isPresented: isPresented, presenting: data, actions: actions) { _ in EmptyView() } }
    @_disfavoredOverload public func alert<S: StringProtocol, T, A: View, M: View>(_ title: S, isPresented: Binding<Bool>, presenting data: T?, @ViewBuilder actions: (T) -> A, @ViewBuilder message: (T) -> M) -> some View { Alerted(content: self, title: Text(title), isPresented: isPresented, actions: data.map(actions), message: data.map(message), isConfirmation: false) }

    public func confirmationDialog<A: View>(_ title: LocalizedStringKey, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: () -> A) -> some View { Alerted(content: self, title: Text(title), isPresented: isPresented, actions: actions(), message: EmptyView(), isConfirmation: true) }
    public func confirmationDialog<A: View, M: View>(_ title: LocalizedStringKey, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: () -> A, @ViewBuilder message: () -> M) -> some View { Alerted(content: self, title: Text(title), isPresented: isPresented, actions: actions(), message: message(), isConfirmation: true) }
    @_disfavoredOverload public func confirmationDialog<S: StringProtocol, A: View, M: View>(_ title: S, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: () -> A, @ViewBuilder message: () -> M) -> some View { Alerted(content: self, title: Text(title), isPresented: isPresented, actions: actions(), message: message(), isConfirmation: true) }
    @_disfavoredOverload public func confirmationDialog<S: StringProtocol, T, A: View, M: View>(_ title: S, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, presenting data: T?, @ViewBuilder actions: (T) -> A, @ViewBuilder message: (T) -> M) -> some View { Alerted(content: self, title: Text(title), isPresented: isPresented, actions: data.map(actions), message: data.map(message), isConfirmation: true) }
    public func dialogSuppressionToggle(_ title: LocalizedStringKey, isSuppressed: Binding<Bool>) -> some View { environment(\.suppression, (Text(title), isSuppressed)) }
}

// MARK: Focus

final class FocusBox: ModifierBox {
    var isOn = false, tell: (Bool) -> Void = { _ in }
    private weak var watched: NSWindow?
    private var field: NSView? { (content.first(where: { $0 is ViewBox }) as? ViewBox)?.view }
    private var isFocused: Bool { guard let field, let now = host.window?.firstResponder else { return false }; return now === field || (now as? NSTextView)?.field === field }
    func apply() {
        watch()
        guard let window = host.window, isOn != isFocused else { return }
        window.makeFirstResponder(isOn ? field : nil)
    }
    private func watch() {
        guard let window = host.window, window !== watched else { return }
        watched?.focusObservers[ObjectIdentifier(self)] = nil
        watched = window
        window.focusObservers[ObjectIdentifier(self)] = { [weak self] in guard let self else { return }; if isFocused != isOn { isOn = isFocused; tell(isOn) } }
    }
    override func placed() { let isNew = watched == nil; watch(); if isNew, isOn { Updates.after { [weak self] in self?.apply() } } }
    override func removed() { watched?.focusObservers[ObjectIdentifier(self)] = nil }
}
struct Focusing: BoxModifier {
    let isOn: Bool, tell: (Bool) -> Void
    func make(_ host: HostView) -> FocusBox { FocusBox(host) }
    func apply(to box: FocusBox, _ env: EnvironmentValues) { box.tell = tell; if box.isOn != isOn { box.isOn = isOn; Updates.after { [weak box] in box?.apply() } } }
}
struct Focused<Content: View, V: Hashable>: View {
    let content: Content, binding: FocusState<V>.Binding, value: V, none: V?
    var body: some View { content.boxed(Focusing(isOn: binding.wrappedValue == value) { on in if on { binding.wrappedValue = value } else if binding.wrappedValue == value, let none { binding.wrappedValue = none } }) }
}
extension View {
    public func focused(_ condition: FocusState<Bool>.Binding) -> some View { Focused(content: self, binding: condition, value: true, none: false) }
    public func focused<V: Hashable>(_ binding: FocusState<V?>.Binding, equals value: V) -> some View { Focused(content: self, binding: binding, value: V?.some(value), none: V?.none) }
    public func focusable(_ isFocusable: Bool = true) -> some View { self }
    public func focusEffectDisabled(_ isDisabled: Bool = true) -> some View { self }
}

// MARK: Drag and drop, inside a window

@MainActor enum ViewDrag { static var provider: NSItemProvider?; static weak var target: DropBox? }
final class DragBox: ModifierBox {
    var give: () -> NSItemProvider = { NSItemProvider() }
    fileprivate var shift: CGPoint? { willSet { repaint() } }
    override var painted: CGRect { shift.map { super.painted.offsetBy(dx: $0.x, dy: $0.y) } ?? super.painted }
    override func recognizers(at p: CGPoint) -> [Recognizer] { [ViewDragRecognizer(self)] }
    override func trait<T>(_ path: KeyPath<Traits, T?>) -> T? { path == \Traits.zIndex && shift != nil ? 1_000 as? T : super.trait(path) }
    override func paint(in context: CGContext) {
        guard let shift else { return super.paint(in: context) }
        sd_context_begin_layer(context.sd, 0.7, 0)
        let before = sd_context_transform(context.sd)
        context.translateBy(x: shift.x, y: shift.y)
        super.paint(in: context)
        sd_context_set_transform(context.sd, before)
        sd_context_end_layer(context.sd)
    }
}
private final class ViewDragRecognizer: Recognizer {
    private var start = CGPoint.zero, isDragging = false
    private var dragged: DragBox? { box as? DragBox }
    override func down(_ p: CGPoint, _ event: NSEvent) -> Bool { start = p; return false }
    override func moved(_ p: CGPoint, _ event: NSEvent) -> Bool {
        guard let dragged else { return false }
        if !isDragging { guard hypot(p.x - start.x, p.y - start.y) > 5 else { return false }; isDragging = true; ViewDrag.provider = dragged.give() }
        dragged.shift = CGPoint(x: p.x - start.x, y: p.y - start.y)
        aim(dragged.host.root.dropBox(at: p, but: dragged))
        dragged.repaint()
        return true
    }
    private func aim(_ box: DropBox?) { if box !== ViewDrag.target { ViewDrag.target?.isTargeted?.wrappedValue = false; ViewDrag.target = box; box?.isTargeted?.wrappedValue = true } }
    override func up(_ p: CGPoint, _ event: NSEvent) -> Bool {
        guard isDragging else { return false }
        let target = ViewDrag.target, provider = ViewDrag.provider
        cancel()
        if let target, let provider { _ = target.drop([provider]) }
        return true
    }
    override func cancel() { aim(nil); ViewDrag.provider = nil; isDragging = false; dragged?.shift = nil; dragged?.repaint() }
}
final class DropBox: ModifierBox { var isTargeted: Binding<Bool>?, drop: ([NSItemProvider]) -> Bool = { _ in false } }
extension Box {
    func dropBox(at p: CGPoint, but dragged: Box) -> DropBox? { first { box in guard let box = box as? DropBox, box.isShown, box.bounds.contains(box.fromHost(p)) else { return false }; return !dragged.ancestors.contains { $0 === box } && !box.ancestors.contains { $0 === dragged } } as? DropBox }
}
struct Draggable: BoxModifier { let give: () -> NSItemProvider
    func make(_ host: HostView) -> DragBox { DragBox(host) }
    func apply(to box: DragBox, _ env: EnvironmentValues) { box.give = give }
}
struct Droppable: BoxModifier { let isTargeted: Binding<Bool>?, drop: ([NSItemProvider]) -> Bool
    func make(_ host: HostView) -> DropBox { DropBox(host) }
    func apply(to box: DropBox, _ env: EnvironmentValues) { box.isTargeted = isTargeted; box.drop = drop }
}
extension View {
    public func onDrag(_ data: @escaping () -> NSItemProvider) -> some View { boxed(Draggable(give: data)) }
    public func onDrop(of types: [UTType], isTargeted: Binding<Bool>?, perform action: @escaping ([NSItemProvider]) -> Bool) -> some View { boxed(Droppable(isTargeted: isTargeted, drop: action)) }
}
