import Foundation
import SDPlatform

// MARK: What follows the mouse

/// Follows the mouse from its press to its release. Those of the views under the mouse start together, the innermost first; one that claims it stops the others.
@MainActor class Recognizer {
    weak var box: Box?
    /// Goes on with the others.
    var isSimultaneous = false
    init(_ box: Box) { self.box = box }
    /// `p` is in the host. Each returns whether it takes the mouse for itself from now on.
    func down(_ p: CGPoint, _ event: NSEvent) -> Bool { false }
    func moved(_ p: CGPoint, _ event: NSEvent) -> Bool { false }
    func up(_ p: CGPoint, _ event: NSEvent) -> Bool { false }
    func cancel() {}
}
final class TapRecognizer: Recognizer {
    private let count: Int, action: (CGPoint) -> Void
    private var start = CGPoint.zero
    init(_ box: Box, count: Int, action: @escaping (CGPoint) -> Void) { self.count = count; self.action = action; super.init(box) }
    override func down(_ p: CGPoint, _ event: NSEvent) -> Bool { start = p; return false }
    override func up(_ p: CGPoint, _ event: NSEvent) -> Bool {
        guard hypot(p.x - start.x, p.y - start.y) < 8, event.clickCount > 0, event.clickCount % count == 0, let box else { return false }
        action(box.fromHost(p))
        return true
    }
}
/// A button held down: lit while the mouse is on it.
final class PressRecognizer: Recognizer {
    private let changed: (Bool) -> Void, action: () -> Void
    private var isIn = false
    init(_ box: Box, changed: @escaping (Bool) -> Void, action: @escaping () -> Void) { self.changed = changed; self.action = action; super.init(box) }
    private func follow(_ p: CGPoint) { let now = box.map { $0.bounds.insetBy(dx: -4, dy: -4).contains($0.fromHost(p)) } ?? false; if now != isIn { isIn = now; changed(now) } }
    override func down(_ p: CGPoint, _ event: NSEvent) -> Bool { follow(p); return true }
    override func moved(_ p: CGPoint, _ event: NSEvent) -> Bool { follow(p); return true }
    override func up(_ p: CGPoint, _ event: NSEvent) -> Bool { follow(p); let fires = isIn; cancel(); if fires { action() }; return true }
    override func cancel() { if isIn { isIn = false; changed(false) } }
}
/// All that a control draws by itself and follows: sliders, the thumb of a list…
final class TrackRecognizer: Recognizer {
    private let follow: (CGPoint, Phase) -> Void
    enum Phase { case began, moved, ended }
    init(_ box: Box, follow: @escaping (CGPoint, Phase) -> Void) { self.follow = follow; super.init(box) }
    override func down(_ p: CGPoint, _ event: NSEvent) -> Bool { if let box { follow(box.fromHost(p), .began) }; return true }
    override func moved(_ p: CGPoint, _ event: NSEvent) -> Bool { if let box { follow(box.fromHost(p), .moved) }; return true }
    override func up(_ p: CGPoint, _ event: NSEvent) -> Bool { if let box { follow(box.fromHost(p), .ended) }; return true }
    override func cancel() { if let box { follow(.zero, .ended) } }
}
final class DragRecognizer: Recognizer {
    private let gesture: DragGesture
    private var start = CGPoint.zero, isDragging = false, began = 0.0
    private var last: DragGesture.Value?
    init(_ box: Box, _ gesture: DragGesture) { self.gesture = gesture; super.init(box) }
    private func value(_ p: CGPoint) -> DragGesture.Value {
        func place(_ p: CGPoint) -> CGPoint { box.map { gesture.space.point(p, for: $0) } ?? p }
        let a = place(start), b = place(p)
        return .init(time: .now, location: b, startLocation: a)
    }
    override func down(_ p: CGPoint, _ event: NSEvent) -> Bool { start = p; if gesture.minimumDistance <= 0 { isDragging = true; change(p); return true }; return false }
    private func change(_ p: CGPoint) { let v = value(p); last = v; gesture.changes.forEach { $0(v) } }
    override func moved(_ p: CGPoint, _ event: NSEvent) -> Bool {
        if !isDragging { guard hypot(p.x - start.x, p.y - start.y) >= gesture.minimumDistance else { return false }; isDragging = true }
        change(p)
        return true
    }
    override func up(_ p: CGPoint, _ event: NSEvent) -> Bool {
        guard isDragging else { return false }
        isDragging = false
        let v = value(p)
        gesture.ends.forEach { $0(v) }
        gesture.resets.forEach { $0() }
        return true
    }
    override func cancel() { if isDragging { isDragging = false; gesture.resets.forEach { $0() } } }
}
final class WindowDragRecognizer: Recognizer {
    private var start = CGPoint.zero
    override func down(_ p: CGPoint, _ event: NSEvent) -> Bool { start = p; return false }
    override func moved(_ p: CGPoint, _ event: NSEvent) -> Bool {
        guard hypot(p.x - start.x, p.y - start.y) >= 3 else { return false }
        event.window?.moveWithMouse()
        return true
    }
    override func up(_ p: CGPoint, _ event: NSEvent) -> Bool { if event.clickCount == 2 { event.window?.zoom(nil); return true }; return false }
}

// MARK: Gestures

@MainActor @preconcurrency public protocol Gesture<Value> {
    associatedtype Value
    func _recognizer(_ place: _GesturePlace) -> _GestureRecognizer
}
/// What the protocol can show of them.
public struct _GesturePlace { let box: Box }
public struct _GestureRecognizer { let recognizer: Recognizer }

public struct TapGesture: Gesture {
    let count: Int
    var ends: [() -> Void] = []
    public init(count: Int = 1) { self.count = count }
    public func onEnded(_ action: @escaping (()) -> Void) -> TapGesture { var new = self; new.ends.append { action(()) }; return new }
    public func _recognizer(_ place: _GesturePlace) -> _GestureRecognizer { let ends = ends; return .init(recognizer: TapRecognizer(place.box, count: count) { _ in ends.forEach { $0() } }) }
    public typealias Value = Void
}
public struct SpatialTapGesture: Gesture {
    public struct Value: Equatable, Sendable { public let location: CGPoint }
    let count: Int
    var ends: [(Value) -> Void] = []
    public init(count: Int = 1) { self.count = count }
    public func onEnded(_ action: @escaping (Value) -> Void) -> Self { var new = self; new.ends.append(action); return new }
    public func _recognizer(_ place: _GesturePlace) -> _GestureRecognizer { let ends = ends; return .init(recognizer: TapRecognizer(place.box, count: count) { p in ends.forEach { $0(Value(location: p)) } }) }
}
public struct DragGesture: Gesture {
    public struct Value: Equatable, Sendable { public let time: Date, location, startLocation: CGPoint
        public var translation: CGSize { CGSize(width: location.x - startLocation.x, height: location.y - startLocation.y) }
        public var predictedEndTranslation: CGSize { translation }
    }
    let minimumDistance: CGFloat, space: CoordinateSpace
    var changes: [(Value) -> Void] = [], ends: [(Value) -> Void] = [], resets: [() -> Void] = []
    public init(minimumDistance: CGFloat = 10, coordinateSpace: CoordinateSpace = .local) { self.minimumDistance = minimumDistance; space = coordinateSpace }
    public func onChanged(_ action: @escaping (Value) -> Void) -> Self { var new = self; new.changes.append(action); return new }
    public func onEnded(_ action: @escaping (Value) -> Void) -> Self { var new = self; new.ends.append(action); return new }
    public func updating<S>(_ state: GestureState<S>, body: @escaping (Value, inout S, inout Transaction) -> Void) -> Self {
        var new = self
        let storage = state.storage, initial = state.initial
        new.changes.append { v in guard let storage else { return }; var value = storage.quietly, transaction = Transaction(); body(v, &value, &transaction); storage.value = value }
        new.resets.append { storage?.value = initial }
        return new
    }
    public func _recognizer(_ place: _GesturePlace) -> _GestureRecognizer { .init(recognizer: DragRecognizer(place.box, self)) }
}
public struct WindowDragGesture: Gesture {
    public typealias Value = Void
    public init() {}
    public func _recognizer(_ place: _GesturePlace) -> _GestureRecognizer { .init(recognizer: WindowDragRecognizer(place.box)) }
}

final class GestureBox: ModifierBox {
    var make: ((Box) -> Recognizer)?
    override func recognizers(at p: CGPoint) -> [Recognizer] { make.map { [$0(self)] } ?? [] }
}
struct Gestured<G: Gesture>: BoxModifier {
    let gesture: G, isSimultaneous: Bool, isOn: Bool
    func make(_ host: HostView) -> GestureBox { GestureBox(host) }
    func apply(to box: GestureBox, _ env: EnvironmentValues) {
        let gesture = gesture, isSimultaneous = isSimultaneous
        box.make = isOn && env.isEnabled ? { box in let new = gesture._recognizer(.init(box: box)).recognizer; new.isSimultaneous = isSimultaneous; return new } : nil
    }
}
public struct GestureMask: OptionSet, Sendable { public let rawValue: UInt32; public init(rawValue: UInt32) { self.rawValue = rawValue }; public static let none: Self = [], gesture = Self(rawValue: 1), subviews = Self(rawValue: 2), all: Self = [.gesture, .subviews] }
extension View {
    public func gesture<G: Gesture>(_ gesture: G, including mask: GestureMask = .all) -> some View { boxed(Gestured(gesture: gesture, isSimultaneous: false, isOn: mask.contains(.gesture))) }
    public func gesture<G: Gesture>(_ gesture: G, isEnabled: Bool) -> some View { boxed(Gestured(gesture: gesture, isSimultaneous: false, isOn: isEnabled)) }
    public func simultaneousGesture<G: Gesture>(_ gesture: G, including mask: GestureMask = .all) -> some View { boxed(Gestured(gesture: gesture, isSimultaneous: true, isOn: mask.contains(.gesture))) }
    public func highPriorityGesture<G: Gesture>(_ gesture: G) -> some View { self.gesture(gesture) }
    public func onTapGesture(count: Int = 1, perform action: @escaping () -> Void) -> some View { gesture(TapGesture(count: count).onEnded { _ in action() }) }
    public func onTapGesture(count: Int = 1, coordinateSpace: CoordinateSpace = .local, perform action: @escaping (CGPoint) -> Void) -> some View { gesture(SpatialTapGesture(count: count).onEnded { action($0.location) }) }
}

// MARK: Spaces

public struct CoordinateSpace: Hashable, @unchecked Sendable {
    enum Kind: Hashable { case local, global, name(AnyHashable) }
    let kind: Kind
    public static let local = Self(kind: .local), global = Self(kind: .global)
    public static func named(_ name: some Hashable) -> Self { Self(kind: .name(AnyHashable(name))) }
    /// A place of the host, in this space for `box`.
    @MainActor func point(_ p: CGPoint, for box: Box) -> CGPoint {
        switch kind {
        case .local: box.fromHost(p)
        case .global: p
        case .name(let name): (sequence(first: box as Box, next: \.parent).first { ($0 as? SpaceBox)?.name == name })?.fromHost(p) ?? p
        }
    }
}
final class SpaceBox: ModifierBox { var name: AnyHashable? }
struct Space: BoxModifier { let space: CoordinateSpace
    func make(_ host: HostView) -> SpaceBox { SpaceBox(host) }
    func apply(to box: SpaceBox, _ env: EnvironmentValues) { if case .name(let name) = space.kind { box.name = name } }
}

@MainActor public struct GeometryProxy {
    weak var box: Box?
    public let size: CGSize
    public var safeAreaInsets: EdgeInsets { EdgeInsets() }
    public func frame(in space: CoordinateSpace) -> CGRect {
        guard let box else { return CGRect(origin: .zero, size: size) }
        let f = box.frameInHost, a = space.point(f.origin, for: box), b = space.point(CGPoint(x: f.maxX, y: f.maxY), for: box)
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }
}
extension GeometryProxy: Comparing { nonisolated func isSame(as other: GeometryProxy) -> Bool { MainActor.assumeIsolated { size == other.size && box === other.box } } }

public struct GeometryReader<Content: View>: PrimitiveView {
    let content: (GeometryProxy) -> Content
    public init(@ViewBuilder content: @escaping (GeometryProxy) -> Content) { self.content = content }
    func makeElement(_ context: ElementContext) -> ViewElement<Self> { GeometryElement(self, context) }
}
final class ReaderBox: Box {
    var sized: (CGSize) -> Void = { _ in }
    override func measure(_ p: Proposal) -> CGSize { let s = CGSize(width: p.width ?? 10, height: p.height ?? 10); return CGSize(width: s.width.isFinite ? s.width : 10_000, height: s.height.isFinite ? s.height : 10_000) }
    override func arrange(_ p: Proposal) { sized(size); for child in children { child.place(.zero, Proposal(size)) } }
    override var keepsSize: Bool { true }
}
/// Its content is made once its size is known, and again when it changes.
final class GeometryElement<Content: View>: ViewElement<GeometryReader<Content>> {
    private let box: ReaderBox
    private var child: ViewElement<Content>?
    private var size: CGSize?
    override init(_ view: GeometryReader<Content>, _ context: ElementContext) {
        box = ReaderBox(context.host)
        super.init(view, context)
        box.sized = { [unowned self] new in if new != size { size = new; build() } }
    }
    override var boxes: [Box] { [box] }
    override func boxesChanged() { if let child { box.setChildren(child.boxes) } }
    private func build() {
        guard let size else { return }
        let content = tracked { view.content(GeometryProxy(box: box, size: size)) }
        if let child { child.update(content, env) } else { let made = Content._make(content, in: context()); child = made; box.setChildren(made.boxes) }
    }
    override func rebuild() { isDirty = false; build() }
    override func update(_ new: GeometryReader<Content>, _ env: EnvironmentValues) { super.update(new, env); build() }
    override func unmount() { super.unmount(); child?.unmount(); box.removed() }
}

/// Told after each layout of the host.
@MainActor protocol Watching: Box { func laidOut() }
final class GeometryWatchBox: ModifierBox, Watching {
    var look: (GeometryProxy) -> Void = { _ in }
    func laidOut() { look(GeometryProxy(box: self, size: size)) }
    override init(_ host: HostView) { super.init(host); host.watchers[ObjectIdentifier(self)] = self }
    override func removed() { host.watchers[ObjectIdentifier(self)] = nil }
}
struct GeometryWatch<T: Equatable>: BoxModifier {
    final class Memory { var last: T? }
    let read: (GeometryProxy) -> T, action: (T, T) -> Void
    func make(_ host: HostView) -> GeometryWatchBox { GeometryWatchBox(host) }
    func apply(to box: GeometryWatchBox, _ env: EnvironmentValues) {
        let memory = box.memory as? Memory ?? Memory(), read = read, action = action
        box.memory = memory
        box.look = { proxy in
            let new = read(proxy), old = memory.last
            guard new != old else { return }
            memory.last = new
            Updates.after { action(old ?? new, new) }
        }
    }
}
extension GeometryWatchBox { var memory: AnyObject? { get { kept } set { kept = newValue } } }
extension View {
    public func coordinateSpace(_ space: CoordinateSpace) -> some View { boxed(Space(space: space)) }
    public func onGeometryChange<T: Equatable>(for type: T.Type, of read: @escaping (GeometryProxy) -> T, action: @escaping (T) -> Void) -> some View { boxed(GeometryWatch(read: read) { action($1) }) }
    public func onGeometryChange<T: Equatable>(for type: T.Type, of read: @escaping (GeometryProxy) -> T, action: @escaping (T, T) -> Void) -> some View { boxed(GeometryWatch(read: read, action: action)) }
}

// MARK: The mouse over a view

public enum HoverPhase: Equatable, Sendable { case active(CGPoint), ended }
final class HoverBox: ModifierBox {
    var changed: ((Bool) -> Void)?, hovering: ((HoverPhase) -> Void)?, space = CoordinateSpace.local
    private(set) var isHovered = false
    override init(_ host: HostView) { super.init(host); host.hovers[ObjectIdentifier(self)] = self }
    override func removed() { host.hovers[ObjectIdentifier(self)] = nil }
    func follow(_ p: CGPoint?) {
        let isIn = p != nil
        if isIn, let p { hovering?(.active(space.point(p, for: self))) } else if isHovered { hovering?(.ended) }
        if isIn != isHovered { isHovered = isIn; changed?(isIn) }
    }
}
struct Hover: BoxModifier {
    var changed: ((Bool) -> Void)?, hovering: ((HoverPhase) -> Void)?, space = CoordinateSpace.local
    func make(_ host: HostView) -> HoverBox { HoverBox(host) }
    func apply(to box: HoverBox, _ env: EnvironmentValues) { box.changed = changed; box.hovering = hovering; box.space = space }
}
public struct PointerStyle: Equatable, Sendable {
    let cursor: Int
    public enum FrameResizePosition: Sendable { case top, leading, bottom, trailing, topLeading, topTrailing, bottomLeading, bottomTrailing }
    public static let `default` = Self(cursor: 0), horizontalText = Self(cursor: 1), link = Self(cursor: 2), columnResize = Self(cursor: 3), rowResize = Self(cursor: 4), rectSelection = Self(cursor: 5), grabIdle = Self(cursor: 6), grabActive = Self(cursor: 7)
    public static func frameResize(position: FrameResizePosition) -> Self { [.top, .bottom].contains(position) ? rowResize : columnResize }
}
final class PointerBox: ModifierBox { var cursor: NSCursor?; override func cursor(at p: CGPoint) -> NSCursor? { cursor } }
struct Pointer: BoxModifier { let style: PointerStyle?
    func make(_ host: HostView) -> PointerBox { PointerBox(host) }
    func apply(to box: PointerBox, _ env: EnvironmentValues) { box.cursor = style.map { NSCursor(Int32($0.cursor)) } }
}
/// What is said when the mouse stays on it.
final class HelpBox: ModifierBox { var text = "" }
struct Help: BoxModifier { let text: String
    func make(_ host: HostView) -> HelpBox { HelpBox(host) }
    func apply(to box: HelpBox, _ env: EnvironmentValues) { box.text = text }
}
extension View {
    public func onHover(perform action: @escaping (Bool) -> Void) -> some View { boxed(Hover(changed: action)) }
    public func onContinuousHover(coordinateSpace: CoordinateSpace = .local, perform action: @escaping (HoverPhase) -> Void) -> some View { boxed(Hover(hovering: action, space: coordinateSpace)) }
    public func pointerStyle(_ style: PointerStyle?) -> some View { boxed(Pointer(style: style)) }
    public func help(_ text: LocalizedStringKey) -> some View { boxed(Help(text: Text(text).plain)) }
    @_disfavoredOverload public func help<S: StringProtocol>(_ text: S) -> some View { boxed(Help(text: String(text))) }
    public func help(_ text: Text) -> some View { boxed(Help(text: text.plain)) }
}
