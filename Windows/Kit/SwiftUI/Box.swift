import Foundation
import SDPlatform

/// The size offered to a view: nil for as large as it'd like to be.
struct Proposal: Equatable {
    var width: CGFloat?, height: CGFloat?
    static let ideal = Proposal(), least = Proposal(width: 0, height: 0), most = Proposal(width: .infinity, height: .infinity)
    init(width: CGFloat? = nil, height: CGFloat? = nil) { self.width = width; self.height = height }
    init(_ size: CGSize) { width = size.width; height = size.height }
    subscript(axis: Axis) -> CGFloat? { get { axis == .horizontal ? width : height } set { if axis == .horizontal { width = newValue } else { height = newValue } } }
    func inset(_ e: EdgeInsets) -> Proposal { Proposal(width: width.map { max(0, $0 - e.leading - e.trailing) }, height: height.map { max(0, $0 - e.top - e.bottom) }) }
}
extension CGSize { subscript(axis: Axis) -> CGFloat { get { axis == .horizontal ? width : height } set { if axis == .horizontal { width = newValue } else { height = newValue } } } }
extension CGPoint { subscript(axis: Axis) -> CGFloat { get { axis == .horizontal ? x : y } set { if axis == .horizontal { x = newValue } else { y = newValue } } } }
extension Axis { var other: Axis { self == .horizontal ? .vertical : .horizontal } }

/// What a view says about itself to the one it's in.
struct Traits {
    var priority: Double?, zIndex: Double?, tag: AnyHashable?
    var rowInsets: EdgeInsets?, hidesSeparator: Bool?, rowBackground: RowBackground?
}

/// Something with a place on screen: y goes down from its top left corner.
@MainActor class Box {
    let host: HostView
    private(set) weak var parent: Box?
    private(set) var children: [Box] = []
    var origin = CGPoint.zero
    private(set) var size = CGSize.zero
    var identity: AnyHashable?
    var moved: ForEachPlace?
    var traits = Traits()

    init(_ host: HostView) { self.host = host }

    func setChildren(_ new: [Box]) {
        guard !new.elementsEqual(children, by: ===) else { return }
        repaint()
        for child in children where child.parent === self { child.parent = nil }
        children = new
        for child in new { child.parent = self }
        invalidate()
    }
    func trait<T>(_ path: KeyPath<Traits, T?>) -> T? { traits[keyPath: path] }
    /// Under what only changes how it's shown.
    var core: Box { self }

    // MARK: Layout

    private var sizes: [(Proposal, CGSize)] = []
    private var proposal: Proposal?
    private(set) var isStale = true

    func measure(_ p: Proposal) -> CGSize { children.first?.fit(p) ?? .zero }
    /// Places what is in it, `size` being its own.
    func arrange(_ p: Proposal) { for child in children { child.place(.zero, p) } }

    final func fit(_ p: Proposal) -> CGSize {
        if let known = sizes.first(where: { $0.0 == p }) { return known.1 }
        let new = measure(p)
        if sizes.count > 7 { sizes.removeFirst() }
        sizes.append((p, new))
        return new
    }
    final func place(_ at: CGPoint, _ p: Proposal) {
        let new = fit(p)
        if origin != at || size != new { repaint() }
        origin = at
        guard isStale || proposal != p || size != new else { return }
        isStale = false
        proposal = p
        size = new
        arrange(p)
        placed()
    }
    func placed() {}
    final func unplace() { isStale = true }
    /// It, or something in it, may have another size. Those above are to be placed again, up to the top.
    final func invalidate() {
        var box: Box? = self, changesSize = true
        while let current = box {
            if current.keepsSize, current !== self { changesSize = false }
            if changesSize { current.sizes = [] }
            current.isStale = true
            box = current.parent
        }
        host.boxesNeedLayout()
    }
    /// Those of it and of what is around it, up to `top`, are worked out again.
    final func forgetSizes(upTo top: Box) { var box: Box? = self; while let current = box { current.sizes = []; current.isStale = true; if current === top { return }; box = current.parent } }
    /// Whether its size is never that of what is in it.
    var keepsSize: Bool { false }
    /// It isn't drawn as it was: where it is now, and where it will be.
    final func repaint() { host.changed(self) }
    /// All that it draws, in its own space: what is in it may be larger than it is, or elsewhere.
    var painted: CGRect {
        var area = bounds.insetBy(dx: -3, dy: -3)
        if !(self is any Clipping) { for child in children where !hides(child) { area = area.union(child.outward(child.painted)) } }
        return area
    }
    /// A part of it, in the space of the one it's in: what is around it if it's turned.
    final func outward(_ r: CGRect) -> CGRect {
        let corners = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)].map { outward($0) }
        let x = corners.map(\.x), y = corners.map(\.y)
        return CGRect(x: x.min()!, y: y.min()!, width: x.max()! - x.min()!, height: y.max()! - y.min()!)
    }
    /// The part of the host where it's drawn, nil when it isn't.
    final var paintedInHost: CGRect? {
        guard isShown else { return nil }
        var area = painted, box = self
        while true {
            area = box.outward(area)
            guard let above = box.parent else { return area }
            if above is any Clipping { area = area.intersection(above.bounds) }
            if let shadow = above as? ShadowBox { area = area.insetBy(dx: -shadow.reach, dy: -shadow.reach) }
            if area.isNull { return nil }
            box = above
        }
    }

    /// The distance from its top to the baseline of its first or last line.
    func baseline(last: Bool) -> CGFloat? {
        guard let child = last ? children.last : children.first else { return nil }
        return child.baseline(last: last).map { $0 + child.origin.y }
    }
    /// Before it's placed: at that size.
    func baseline(last: Bool, at p: Proposal) -> CGFloat? { nil }

    // MARK: Drawing

    func paint(in context: CGContext) { paintChildren(in: context) }
    final func paintChildren(in context: CGContext) {
        if children.count > 1, children.contains(where: { $0.trait(\.zIndex) != nil }) {
            for child in children.enumerated().sorted(by: { ($0.element.trait(\.zIndex) ?? 0, $0.offset) < ($1.element.trait(\.zIndex) ?? 0, $1.offset) }) { child.element.paintPlaced(in: context) }
        } else { for child in children { child.paintPlaced(in: context) } }
    }
    final func paintPlaced(in context: CGContext) {
        let before = sd_context_transform(context.sd)
        sd_context_set_transform(context.sd, CGAffineTransform(translationX: origin.x, y: origin.y).concatenating(CGAffineTransform(before)).sd)
        paint(in: context)
        sd_context_set_transform(context.sd, before)
    }
    var bounds: CGRect { CGRect(origin: .zero, size: size) }

    // MARK: Places

    /// From its space to that of the one it's in.
    func outward(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + origin.x, y: p.y + origin.y) }
    func inward(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - origin.x, y: p.y - origin.y) }
    final func toHost(_ p: CGPoint) -> CGPoint { var p = p, box: Box? = self; while let current = box { p = current.outward(p); box = current.parent }; return p }
    final func fromHost(_ p: CGPoint) -> CGPoint { var path: [Box] = [], box: Box? = self; while let current = box { path.append(current); box = current.parent }; return path.reversed().reduce(p) { $1.inward($0) } }
    final var frameInHost: CGRect { let a = toHost(.zero), b = toHost(CGPoint(x: size.width, y: size.height)); return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y)) }
    final func ancestor<B: Box>(_: B.Type) -> B? { var box = parent; while let current = box { if let found = current as? B { return found }; box = current.parent }; return nil }
    final var ancestors: some Sequence<Box> { sequence(first: self, next: \.parent) }

    // MARK: Mouse

    /// What the mouse is on: the deepest box that shows something at this place of it.
    func hit(_ p: CGPoint) -> Box? {
        for child in children.count > 1 ? children.enumerated().sorted(by: { ($0.element.trait(\.zIndex) ?? 0, $0.offset) > ($1.element.trait(\.zIndex) ?? 0, $1.offset) }).map(\.element) : children { if let found = child.hit(child.inward(p)) { return found } }
        return shows(p) ? self : nil
    }
    func shows(_ p: CGPoint) -> Bool { false }
    /// Whether this one, in it, isn't on screen.
    func hides(_ child: Box) -> Bool { false }
    /// Whether one in it is painted over another one.
    func paints(_ a: Box, over b: Box) -> Bool {
        let za = a.trait(\.zIndex) ?? 0, zb = b.trait(\.zIndex) ?? 0
        return za != zb ? za > zb : (children.firstIndex { $0 === a } ?? 0) > (children.firstIndex { $0 === b } ?? 0)
    }
    /// What follows the mouse when it's pressed there.
    func recognizers(at p: CGPoint) -> [Recognizer] { [] }

    /// The one to show there, nil to leave it to the one it's in.
    func cursor(at p: CGPoint) -> NSCursor? { nil }

    // MARK: Menus

    /// What it is in a menu.
    func menuItems() -> [NSMenuItem] { children.flatMap { $0.menuItems() } }
    /// The words and the picture in it, for the title of a menu item.
    var words: String { children.map(\.words).filter { !$0.isEmpty }.joined(separator: " ") }
    var picture: NSImage? { children.lazy.compactMap(\.picture).first }

    /// Shown as what explains the text over it.
    func subtitle(_ on: Bool) { for child in children { child.subtitle(on) } }

    /// It's no longer on screen.
    func removed() {}
    final func every(_ body: (Box) -> Void) { body(self); for child in children { child.every(body) } }
}

/// One that changes how another one is placed or shown.
@MainActor class ModifierBox: Box {
    var content: Box { children[0] }
    var secondary: [Box] = []
    /// What the modifier wants to find again.
    var kept: AnyObject?
    override var core: Box { content.core }
    override func trait<T>(_ path: KeyPath<Traits, T?>) -> T? { traits[keyPath: path] ?? content.trait(path) }
    override func baseline(last: Bool) -> CGFloat? { content.baseline(last: last).map { $0 + content.origin.y } }
    override func baseline(last: Bool, at p: Proposal) -> CGFloat? { content.baseline(last: last, at: p) }
    override var moved: ForEachPlace? { get { super.moved ?? content.moved } set { super.moved = newValue } }
    override var identity: AnyHashable? { get { super.identity ?? content.identity } set { super.identity = newValue } }
}

/// A modifier whose work is done by a box around each one it's put on.
@MainActor protocol BoxModifier {
    associatedtype Wrapper: ModifierBox
    func make(_ host: HostView) -> Wrapper
    func apply(to box: Wrapper, _ env: EnvironmentValues)
}

struct Boxed<Content: View, M: BoxModifier>: PrimitiveView {
    let content: Content, modifier: M
    func makeElement(_ context: ElementContext) -> ViewElement<Self> { BoxedElement(self, context) }
}
final class BoxedElement<Content: View, M: BoxModifier>: ViewElement<Boxed<Content, M>> {
    private var child: ViewElement<Content>!
    private var wrappers: [(inner: Box, outer: M.Wrapper)] = []
    override init(_ view: Boxed<Content, M>, _ context: ElementContext) {
        super.init(view, context)
        child = Content._make(view.content, in: self.context())
        wrap()
    }
    override var boxes: [Box] { wrappers.map(\.outer) }
    private func wrap() {
        let inner = child.boxes
        wrappers = inner.map { box in
            if let known = wrappers.first(where: { $0.inner === box }) { return known }
            let outer = view.modifier.make(host)
            outer.setChildren([box])
            view.modifier.apply(to: outer, env)
            return (box, outer)
        }
    }
    override func boxesChanged() {
        let former = wrappers.map(\.outer)
        wrap()
        for box in former where !wrappers.contains(where: { $0.outer === box }) { box.removed() }
        super.boxesChanged()
    }
    override func update(_ new: Boxed<Content, M>, _ env: EnvironmentValues) {
        let changed = !self.env.isSame(as: env) || !Same.of(view.modifier, new.modifier)
        let isContentSame = !changed && Same.of(view.content, new.content)
        super.update(new, env)
        if !isContentSame { child.update(new.content, env) }
        if changed { for wrapper in wrappers { wrapper.outer.repaint(); new.modifier.apply(to: wrapper.outer, env) } }
    }
    override func unmount() { super.unmount(); child.unmount(); wrappers.forEach { $0.outer.removed() } }
}
extension View { func boxed<M: BoxModifier>(_ modifier: M) -> Boxed<Self, M> { Boxed(content: self, modifier: modifier) } }

@MainActor protocol LeafView: PrimitiveView { associatedtype Shown: Box; func makeBox(_ host: HostView) -> Shown; func update(_ box: Shown, _ env: EnvironmentValues) }
extension LeafView { func makeElement(_ context: ElementContext) -> ViewElement<Self> { LeafElement(self, context) } }
final class LeafElement<V: LeafView>: ViewElement<V> {
    private let box: V.Shown
    override init(_ view: V, _ context: ElementContext) { box = view.makeBox(context.host); super.init(view, context); view.update(box, env) }
    override var boxes: [Box] { [box] }
    override func update(_ new: V, _ env: EnvironmentValues) {
        guard !self.env.isSame(as: env) || !Same.of(view, new) else { return }
        super.update(new, env)
        new.update(box, env)
        box.repaint()
    }
    override func unmount() { super.unmount(); box.removed() }
}

/// One box made by a view, with those of its content in it.
@MainActor protocol ContainerView: PrimitiveView { associatedtype Inside: View; associatedtype Shown: Box; var inside: Inside { get }; func makeBox(_ host: HostView) -> Shown; func update(_ box: Shown, _ env: EnvironmentValues); func inner(_ env: EnvironmentValues) -> EnvironmentValues }
extension ContainerView {
    func inner(_ env: EnvironmentValues) -> EnvironmentValues { env }
    func makeElement(_ context: ElementContext) -> ViewElement<Self> { ContainerElement(self, context) }
}
final class ContainerElement<V: ContainerView>: ViewElement<V> {
    private let box: V.Shown
    private var child: ViewElement<V.Inside>!
    private var given: (from: EnvironmentValues, to: EnvironmentValues)
    override init(_ view: V, _ context: ElementContext) {
        box = view.makeBox(context.host)
        given = (context.env, view.inner(context.env))
        super.init(view, context)
        child = V.Inside._make(view.inside, in: self.context(given.to))
        view.update(box, env)
        box.setChildren(child.boxes)
    }
    override var boxes: [Box] { [box] }
    // While it's being made, it takes them once they're all there.
    override func boxesChanged() { if let child { box.setChildren(child.boxes) } }
    override func update(_ new: V, _ env: EnvironmentValues) {
        guard !self.env.isSame(as: env) || !Same.of(view, new) else { return }
        if !given.from.isSame(as: env) { given = (env, new.inner(env)) }
        super.update(new, env)
        child.update(new.inside, given.to)
        new.update(box, env)
        box.repaint()
    }
    override func unmount() { super.unmount(); child.unmount(); box.removed() }
}

/// Changes what the views in it find in the environment.
@MainActor protocol EnvironmentChange { func change(_ env: inout EnvironmentValues) }
struct Surrounded<Content: View, Change: EnvironmentChange>: PrimitiveView {
    let content: Content, change: Change
    func makeElement(_ context: ElementContext) -> ViewElement<Self> { SurroundedElement(self, context) }
}
final class SurroundedElement<Content: View, Change: EnvironmentChange>: ViewElement<Surrounded<Content, Change>> {
    private var child: ViewElement<Content>!
    private var inner: EnvironmentValues
    override init(_ view: Surrounded<Content, Change>, _ context: ElementContext) {
        inner = context.env
        view.change.change(&inner)
        super.init(view, context)
        child = Content._make(view.content, in: self.context(inner))
    }
    override var boxes: [Box] { child?.boxes ?? [] }
    override func update(_ new: Surrounded<Content, Change>, _ env: EnvironmentValues) {
        if !self.env.isSame(as: env) || !Same.of(view.change, new.change) { inner = env; new.change.change(&inner) }
        super.update(new, env)
        child.update(new.content, inner)
    }
    override func unmount() { super.unmount(); child.unmount() }
}
extension View { func surrounded<C: EnvironmentChange>(_ change: C) -> Surrounded<Self, C> { Surrounded(content: self, change: change) } }

struct SetEnvironment<Value>: EnvironmentChange {
    let path: WritableKeyPath<EnvironmentValues, Value>, value: Value
    func change(_ env: inout EnvironmentValues) { env[keyPath: path] = value }
}
struct TransformEnvironment<Value>: EnvironmentChange {
    let path: WritableKeyPath<EnvironmentValues, Value>, transform: (inout Value) -> Void
    func change(_ env: inout EnvironmentValues) { transform(&env[keyPath: path]) }
}
extension View {
    public func environment<Value>(_ path: WritableKeyPath<EnvironmentValues, Value>, _ value: Value) -> some View { surrounded(SetEnvironment(path: path, value: value)) }
    public func transformEnvironment<Value>(_ path: WritableKeyPath<EnvironmentValues, Value>, transform: @escaping (inout Value) -> Void) -> some View { surrounded(TransformEnvironment(path: path, transform: transform)) }
}
