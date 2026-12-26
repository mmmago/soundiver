import Foundation
import SDPlatform

// MARK: Size and place

final class PaddingBox: ModifierBox {
    var insets = EdgeInsets()
    override func measure(_ p: Proposal) -> CGSize { let s = content.fit(p.inset(insets)); return CGSize(width: max(0, s.width + insets.leading + insets.trailing), height: max(0, s.height + insets.top + insets.bottom)) }
    override func arrange(_ p: Proposal) { content.place(CGPoint(x: insets.leading, y: insets.top), p.inset(insets)) }
    override func baseline(last: Bool, at p: Proposal) -> CGFloat? { content.baseline(last: last, at: p.inset(insets)).map { $0 + insets.top } }
}
struct Padding: BoxModifier {
    let insets: EdgeInsets
    func make(_ host: HostView) -> PaddingBox { PaddingBox(host) }
    func apply(to box: PaddingBox, _ env: EnvironmentValues) { if box.insets != insets { box.insets = insets; box.invalidate() } }
}

final class FrameBox: ModifierBox, Animating {
    var alignment = Alignment.center
    /// Those that are set: the others follow the content.
    private var width: Moving?, height: Moving?, limits: Limits?
    struct Limits: Equatable { var minWidth, idealWidth, maxWidth, minHeight, idealHeight, maxHeight: CGFloat? }
    func set(_ w: CGFloat?, _ h: CGFloat?, _ limits: Limits?, _ alignment: Alignment) {
        func change(_ m: inout Moving?, _ v: CGFloat?) { if let v, m != nil { m!.set(v) } else { m = v.map(Moving.init) } }
        let former = (width?.target, height?.target)
        change(&width, w); change(&height, h)
        if former != (w, h) || limits != self.limits || alignment != self.alignment { self.limits = limits; self.alignment = alignment; invalidate() }
        if width?.isMoving == true || height?.isMoving == true { host.move(self) }
    }
    func tick() -> Bool { let a = width?.tick() ?? false, b = height?.tick() ?? false; invalidate(); return a || b }
    private func inner(_ p: Proposal) -> Proposal {
        guard let l = limits else { return Proposal(width: width?.now ?? p.width, height: height?.now ?? p.height) }
        func one(_ v: CGFloat?, _ low: CGFloat?, _ ideal: CGFloat?, _ high: CGFloat?) -> CGFloat? { (v ?? ideal).map { min(max($0, low ?? -.infinity), high ?? .infinity) } }
        return Proposal(width: one(p.width, l.minWidth, l.idealWidth, l.maxWidth), height: one(p.height, l.minHeight, l.idealHeight, l.maxHeight))
    }
    override func measure(_ p: Proposal) -> CGSize {
        if let l = limits {
            let q = inner(p)
            // The content isn't asked when it can't change anything.
            func own(_ axis: Axis) -> CGFloat { content.fit(q)[axis] }
            func one(_ axis: Axis, _ low: CGFloat?, _ ideal: CGFloat?, _ high: CGFloat?) -> CGFloat {
                guard let v = p[axis] else { return ideal ?? min(max(own(axis), low ?? 0), high ?? .infinity) }
                // With both ends, it's as large as what it's offered between them; with one, the content's own size is the other end: never smaller than what is in it.
                let a = low ?? own(axis), b = high ?? max(own(axis), low ?? 0)
                return min(max(v, a), max(a, b))
            }
            return CGSize(width: one(.horizontal, l.minWidth, l.idealWidth, l.maxWidth), height: one(.vertical, l.minHeight, l.idealHeight, l.maxHeight))
        }
        if let width, let height { return CGSize(width: max(0, width.now), height: max(0, height.now)) }
        let s = content.fit(inner(p))
        return CGSize(width: max(0, width?.now ?? s.width), height: max(0, height?.now ?? s.height))
    }
    override func arrange(_ p: Proposal) {
        let q = limits == nil ? inner(p) : Proposal(size), s = content.fit(q)
        content.place(alignment.place(s, in: size), q)
    }
    override func baseline(last: Bool, at p: Proposal) -> CGFloat? { let s = fit(p), q = limits == nil ? inner(p) : Proposal(s); return content.baseline(last: last, at: q).map { $0 + alignment.place(content.fit(q), in: s).y } }
}
struct Frame: BoxModifier {
    let width, height: CGFloat?, limits: FrameBox.Limits?, alignment: Alignment
    func make(_ host: HostView) -> FrameBox { FrameBox(host) }
    func apply(to box: FrameBox, _ env: EnvironmentValues) { box.set(width, height, limits, alignment) }
}

final class FixedBox: ModifierBox {
    var axes: Axis.Set = []
    private func inner(_ p: Proposal) -> Proposal { Proposal(width: axes.contains(.horizontal) ? nil : p.width, height: axes.contains(.vertical) ? nil : p.height) }
    override func measure(_ p: Proposal) -> CGSize { content.fit(inner(p)) }
    override func arrange(_ p: Proposal) { content.place(.zero, inner(p)) }
    override func baseline(last: Bool, at p: Proposal) -> CGFloat? { content.baseline(last: last, at: inner(p)) }
}
struct Fixed: BoxModifier {
    let axes: Axis.Set
    func make(_ host: HostView) -> FixedBox { FixedBox(host) }
    func apply(to box: FixedBox, _ env: EnvironmentValues) { if box.axes != axes { box.axes = axes; box.invalidate() } }
}

final class RatioBox: ModifierBox {
    var ratio: CGFloat?, mode = ContentMode.fit
    private func inner(_ p: Proposal) -> Proposal {
        let own = content.fit(.ideal), r = ratio ?? (own.height > 0 ? own.width / own.height : 1)
        guard r > 0 else { return p }
        switch (p.width, p.height) {
        case (let w?, let h?):
            if w == .infinity, h == .infinity { return p }
            let isWide = h * r <= w
            return isWide == (mode == .fit) ? Proposal(width: h * r, height: h) : Proposal(width: w, height: w / r)
        case (let w?, nil): return Proposal(width: w, height: w / r)
        case (nil, let h?): return Proposal(width: h * r, height: h)
        default: return Proposal(width: own.width, height: own.width / r)
        }
    }
    override func measure(_ p: Proposal) -> CGSize { content.fit(inner(p)) }
    override func arrange(_ p: Proposal) { content.place(.zero, inner(p)) }
}
struct Ratio: BoxModifier {
    let ratio: CGFloat?, mode: ContentMode
    func make(_ host: HostView) -> RatioBox { RatioBox(host) }
    func apply(to box: RatioBox, _ env: EnvironmentValues) { if box.ratio != ratio || box.mode != mode { box.ratio = ratio; box.mode = mode; box.invalidate() } }
}

/// Moved, turned or made larger: only what is seen, not the room it takes.
final class TransformBox: ModifierBox, Animating {
    private var dx = Moving(0), dy = Moving(0), turn = Moving(0), scaleX = Moving(1), scaleY = Moving(1), anchor = UnitPoint.center
    func set(_ offset: CGSize, _ angle: Double, _ scale: CGSize, _ anchor: UnitPoint) {
        repaint()
        self.anchor = anchor
        dx.set(offset.width); dy.set(offset.height); turn.set(angle); scaleX.set(scale.width); scaleY.set(scale.height)
        if dx.isMoving || dy.isMoving || turn.isMoving || scaleX.isMoving || scaleY.isMoving { host.move(self) }
        host.viewsMoved()
        repaint()
    }
    func tick() -> Bool { let all = [dx.tick(), dy.tick(), turn.tick(), scaleX.tick(), scaleY.tick()]; host.viewsMoved(); repaint(); return all.contains(true) }
    private var transform: CGAffineTransform {
        var t = CGAffineTransform(translationX: dx.now, y: dy.now)
        if turn.now != 0 || scaleX.now != 1 || scaleY.now != 1 {
            let x = anchor.x * size.width, y = anchor.y * size.height
            t = t.translatedBy(x: x, y: y).rotated(by: turn.now).scaledBy(x: scaleX.now, y: scaleY.now).translatedBy(x: -x, y: -y)
        }
        return t
    }
    override func paint(in context: CGContext) { context.concatenate(transform); super.paint(in: context) }
    override func outward(_ p: CGPoint) -> CGPoint { super.outward(p.applying(transform)) }
    override func inward(_ p: CGPoint) -> CGPoint { super.inward(p).applying(transform.inverted()) }
}
struct Moved: BoxModifier {
    var offset = CGSize.zero, angle = 0.0, scale = CGSize(width: 1, height: 1), anchor = UnitPoint.center
    func make(_ host: HostView) -> TransformBox { TransformBox(host) }
    func apply(to box: TransformBox, _ env: EnvironmentValues) { box.set(offset, angle, scale, anchor) }
}

/// Its middle at a place of all the room there is.
final class PositionBox: ModifierBox {
    var place = CGPoint.zero
    override func measure(_ p: Proposal) -> CGSize { let s = content.fit(p); return CGSize(width: p.width ?? s.width, height: p.height ?? s.height) }
    override func arrange(_ p: Proposal) { let s = content.fit(p); content.place(CGPoint(x: place.x - s.width / 2, y: place.y - s.height / 2), p) }
}
struct Position: BoxModifier {
    let place: CGPoint
    func make(_ host: HostView) -> PositionBox { PositionBox(host) }
    func apply(to box: PositionBox, _ env: EnvironmentValues) { if box.place != place { box.place = place; box.invalidate() } }
}

// MARK: What is under or over it

/// The content is the first of its children; the others get its size.
final class LayeredBox: ModifierBox {
    var alignment = Alignment.center, isUnder = false
    override func measure(_ p: Proposal) -> CGSize { content.fit(p) }
    override func arrange(_ p: Proposal) { content.place(.zero, p); let q = Proposal(size); for box in secondary { box.place(alignment.place(box.fit(q), in: size), q) } }
    func setSecondary(_ boxes: [Box]) { guard let first = children.first, !boxes.elementsEqual(secondary, by: ===) else { return }; secondary = boxes; setChildren([first] + boxes) }
    override func paint(in context: CGContext) {
        if isUnder { for box in secondary { box.paintPlaced(in: context) }; content.paintPlaced(in: context) } else { super.paint(in: context) }
    }
    override func hit(_ p: CGPoint) -> Box? {
        let over = isUnder ? [] : secondary.reversed() as [Box], under = isUnder ? secondary.reversed() as [Box] : []
        for box in over + [content] + under { if let found = box.hit(box.inward(p)) { return found } }
        return nil
    }
    override func paints(_ a: Box, over b: Box) -> Bool { isUnder && (a === content) != (b === content) ? a === content : super.paints(a, over: b) }
    override func menuItems() -> [NSMenuItem] { content.menuItems() }
    override var words: String { content.words }
    override var picture: NSImage? { content.picture }
}
struct Layered<Content: View, Other: View>: PrimitiveView {
    let content: Content, other: Other, alignment: Alignment, isUnder: Bool
    func makeElement(_ context: ElementContext) -> ViewElement<Self> { LayeredElement(self, context) }
}
final class LayeredElement<Content: View, Other: View>: ViewElement<Layered<Content, Other>> {
    private var child: ViewElement<Content>!
    private var wrappers: [(inner: Box, outer: LayeredBox, other: ViewElement<Other>)] = []
    private var isSettingUp = true
    override init(_ view: Layered<Content, Other>, _ context: ElementContext) {
        super.init(view, context)
        child = Content._make(view.content, in: self.context())
        wrap()
        isSettingUp = false
    }
    override var boxes: [Box] { wrappers.map(\.outer) }
    private func wrap() {
        let inner = child.boxes
        for old in wrappers where !inner.contains(where: { $0 === old.inner }) { old.other.unmount() }
        wrappers = inner.map { box in
            if let known = wrappers.first(where: { $0.inner === box }) { return known }
            let outer = LayeredBox(host)
            outer.isUnder = view.isUnder; outer.alignment = view.alignment
            outer.setChildren([box])
            let other = Other._make(view.other, in: context())
            outer.setSecondary(other.boxes)
            return (box, outer, other)
        }
    }
    override func boxesChanged() {
        guard !isSettingUp else { return }
        let former = wrappers.map(\.outer)
        wrap()
        for w in wrappers { w.outer.setSecondary(w.other.boxes) }
        if !former.elementsEqual(wrappers.map(\.outer), by: ===) { super.boxesChanged() }
    }
    override func update(_ new: Layered<Content, Other>, _ env: EnvironmentValues) {
        super.update(new, env)
        child.update(new.content, env)
        for w in wrappers {
            w.other.update(new.other, env)
            if w.outer.alignment != new.alignment { w.outer.alignment = new.alignment; w.outer.invalidate() }
        }
    }
    override func unmount() { super.unmount(); child.unmount(); wrappers.forEach { $0.other.unmount() } }
}

final class FilledBox: ModifierBox {
    var path: (CGRect) -> PathElements = { _ in PathElements() }, fill = Fill(.clear)
    override func paint(in context: CGContext) { if size.width > 0, size.height > 0 { fill.fill(path(bounds), in: bounds, context) }; super.paint(in: context) }
    override func shows(_ p: CGPoint) -> Bool { bounds.contains(p) && fill.color.resolved(dark: true).a > 0 && path(bounds).contains(p, evenOdd: false) }
}
struct Filled<Style: ShapeStyle, S: Shape>: BoxModifier {
    let style: Style, shape: S
    func make(_ host: HostView) -> FilledBox { FilledBox(host) }
    func apply(to box: FilledBox, _ env: EnvironmentValues) { let shape = shape; box.path = { shape.path(in: $0).elements }; box.fill = style.resolved(env); box.repaint() }
}

// MARK: How it's shown

final class OpacityBox: ModifierBox, Animating {
    private var alpha = Moving(1)
    private var isFirst = true
    func set(_ v: Double) { if isFirst { isFirst = false; alpha = Moving(v) } else { alpha.set(v) }; if alpha.isMoving { host.move(self) }; repaint() }
    func tick() -> Bool { repaint(); return alpha.tick() }
    override func paint(in context: CGContext) {
        let a = Float(max(0, min(1, alpha.now)))
        guard a > 0.002 else { return }
        if a > 0.998 { return super.paint(in: context) }
        sd_context_begin_layer(context.sd, a, 0)
        super.paint(in: context)
        sd_context_end_layer(context.sd)
    }
    override func hit(_ p: CGPoint) -> Box? { alpha.target < 0.002 ? nil : super.hit(p) }
}
struct Opacity: BoxModifier { let value: Double
    func make(_ host: HostView) -> OpacityBox { OpacityBox(host) }
    func apply(to box: OpacityBox, _ env: EnvironmentValues) { box.set(value) }
}
/// It takes its room, and nothing else.
final class HiddenBox: ModifierBox {
    override func paint(in context: CGContext) {}
    override func hit(_ p: CGPoint) -> Box? { nil }
    override func hides(_ child: Box) -> Bool { true }
}
struct Hidden: BoxModifier { func make(_ host: HostView) -> HiddenBox { HiddenBox(host) }; func apply(to box: HiddenBox, _ env: EnvironmentValues) {} }

final class ClipBox: ModifierBox, Clipping {
    func lets(_ p: CGPoint) -> Bool { bounds.contains(p) }
    var path: ((CGRect) -> PathElements)?
    override func paint(in context: CGContext) {
        sd_context_save(context.sd)
        if let shape = path?(bounds) { sd_context_clip_path(context.sd, shape.list, Int32(shape.list.count), false) } else { sd_context_clip_rect(context.sd, bounds.sd) }
        super.paint(in: context)
        sd_context_restore(context.sd)
    }
    override func hit(_ p: CGPoint) -> Box? { bounds.contains(p) && path?(bounds).contains(p, evenOdd: false) != false ? super.hit(p) : nil }
}
struct Clip<S: Shape>: BoxModifier { let shape: S
    func make(_ host: HostView) -> ClipBox { ClipBox(host) }
    func apply(to box: ClipBox, _ env: EnvironmentValues) { let shape = shape; box.path = shape is Rectangle ? nil : { shape.path(in: $0).elements }; box.repaint() }
}
/// In a layer of its own, put over what is there in some way.
final class BlendBox: ModifierBox { var mode: Int32 = 0
    override func paint(in context: CGContext) { sd_context_begin_layer(context.sd, 1, mode); super.paint(in: context); sd_context_end_layer(context.sd) }
}
struct Blend: BoxModifier { let mode: Int32; func make(_ host: HostView) -> BlendBox { BlendBox(host) }; func apply(to box: BlendBox, _ env: EnvironmentValues) { box.mode = mode; box.repaint() } }
final class ShadowBox: ModifierBox { var color = SDColor.clear, radius: CGFloat = 0, offset = CGSize.zero
    var reach: CGFloat { radius * 3 + max(abs(offset.width), abs(offset.height)) }
    override var painted: CGRect { super.painted.insetBy(dx: -reach, dy: -reach) }
    override func paint(in context: CGContext) { sd_context_save(context.sd); sd_context_set_shadow(context.sd, offset.width, offset.height, radius * 2, color); super.paint(in: context); sd_context_restore(context.sd) }
}
struct Shadow: BoxModifier { let color: Color, radius: CGFloat, offset: CGSize
    func make(_ host: HostView) -> ShadowBox { ShadowBox(host) }
    func apply(to box: ShadowBox, _ env: EnvironmentValues) { box.color = color.resolved(dark: env.colorScheme == .dark); box.radius = radius; box.offset = offset; box.repaint() }
}
public enum BlendMode: Sendable { case normal, plusLighter, destinationOut, multiply, screen; var sd: Int32 { switch self { case .plusLighter: 1; case .destinationOut: 3; default: 0 } } }

/// Shown only where the last of its children, the mask, is.
final class MaskHolder: Box {
    var masks = 0
    private var shown: ArraySlice<Box> { children.dropLast(masks) }
    override func measure(_ p: Proposal) -> CGSize { shown.first?.fit(p) ?? .zero }
    override func arrange(_ p: Proposal) { for box in shown { box.place(.zero, p) }; let q = Proposal(size); for box in children.suffix(masks) { box.place(Alignment.center.place(box.fit(q), in: size), q) } }
    override func hit(_ p: CGPoint) -> Box? { shown.reversed().lazy.compactMap { $0.hit($0.inward(p)) }.first }
    override func paint(in context: CGContext) {
        sd_context_begin_layer(context.sd, 1, 0)
        for box in shown { box.paintPlaced(in: context) }
        // All but the mask is erased: the mask is taken out of a plain layer, which is then taken out of the content.
        sd_context_begin_layer(context.sd, 1, 3)
        sd_fill_rect(context.sd, bounds.insetBy(dx: -1, dy: -1).sd, SDColor(r: 0, g: 0, b: 0, a: 1))
        sd_context_begin_layer(context.sd, 1, 3)
        for box in children.suffix(masks) { box.paintPlaced(in: context) }
        for _ in 0..<3 { sd_context_end_layer(context.sd) }
    }
}

// MARK: Traits

final class TraitBox: ModifierBox {}
struct Trait<T>: BoxModifier { let path: WritableKeyPath<Traits, T?>, value: T, changesLayout: Bool
    func make(_ host: HostView) -> TraitBox { TraitBox(host) }
    func apply(to box: TraitBox, _ env: EnvironmentValues) { box.traits[keyPath: path] = value; if changesLayout { box.invalidate() } else { box.repaint() } }
}
final class HitTestingBox: ModifierBox { var isOn = true; override func hit(_ p: CGPoint) -> Box? { isOn ? super.hit(p) : nil } }
struct HitTesting: BoxModifier { let isOn: Bool; func make(_ host: HostView) -> HitTestingBox { HitTestingBox(host) }; func apply(to box: HitTestingBox, _ env: EnvironmentValues) { box.isOn = isOn } }
final class ContentShapeBox: ModifierBox { var path: (CGRect) -> PathElements = { _ in PathElements() }; override func shows(_ p: CGPoint) -> Bool { bounds.contains(p) && path(bounds).contains(p, evenOdd: false) } }
struct ContentShape<S: Shape>: BoxModifier { let shape: S
    func make(_ host: HostView) -> ContentShapeBox { ContentShapeBox(host) }
    func apply(to box: ContentShapeBox, _ env: EnvironmentValues) { let shape = shape; box.path = { shape.path(in: $0).elements } }
}

extension View {
    public func padding(_ insets: EdgeInsets) -> some View { boxed(Padding(insets: insets)) }
    public func padding(_ length: CGFloat) -> some View { padding(EdgeInsets(top: length, leading: length, bottom: length, trailing: length)) }
    public func padding(_ edges: Edge.Set = .all, _ length: CGFloat? = nil) -> some View { let l = length ?? 16; return padding(EdgeInsets(top: edges.contains(.top) ? l : 0, leading: edges.contains(.leading) ? l : 0, bottom: edges.contains(.bottom) ? l : 0, trailing: edges.contains(.trailing) ? l : 0)) }
    public func frame(width: CGFloat? = nil, height: CGFloat? = nil, alignment: Alignment = .center) -> some View { boxed(Frame(width: width, height: height, limits: nil, alignment: alignment)) }
    public func frame(minWidth: CGFloat? = nil, idealWidth: CGFloat? = nil, maxWidth: CGFloat? = nil, minHeight: CGFloat? = nil, idealHeight: CGFloat? = nil, maxHeight: CGFloat? = nil, alignment: Alignment = .center) -> some View { boxed(Frame(width: nil, height: nil, limits: .init(minWidth: minWidth, idealWidth: idealWidth, maxWidth: maxWidth, minHeight: minHeight, idealHeight: idealHeight, maxHeight: maxHeight), alignment: alignment)) }
    public func fixedSize() -> some View { fixedSize(horizontal: true, vertical: true) }
    public func fixedSize(horizontal: Bool, vertical: Bool) -> some View { boxed(Fixed(axes: [horizontal ? .horizontal : [], vertical ? .vertical : []])) }
    public func aspectRatio(_ ratio: CGFloat? = nil, contentMode: ContentMode) -> some View { boxed(Ratio(ratio: ratio, mode: contentMode)) }
    public func scaledToFit() -> some View { aspectRatio(contentMode: .fit) }
    public func scaledToFill() -> some View { aspectRatio(contentMode: .fill) }
    public func offset(x: CGFloat = 0, y: CGFloat = 0) -> some View { boxed(Moved(offset: CGSize(width: x, height: y))) }
    public func offset(_ offset: CGSize) -> some View { boxed(Moved(offset: offset)) }
    public func rotationEffect(_ angle: Angle, anchor: UnitPoint = .center) -> some View { boxed(Moved(angle: angle.radians, anchor: anchor)) }
    public func scaleEffect(_ scale: CGFloat, anchor: UnitPoint = .center) -> some View { boxed(Moved(scale: CGSize(width: scale, height: scale), anchor: anchor)) }
    public func scaleEffect(x: CGFloat = 1, y: CGFloat = 1, anchor: UnitPoint = .center) -> some View { boxed(Moved(scale: CGSize(width: x, height: y), anchor: anchor)) }
    public func position(_ place: CGPoint) -> some View { boxed(Position(place: place)) }
    public func position(x: CGFloat = 0, y: CGFloat = 0) -> some View { position(CGPoint(x: x, y: y)) }
    public func opacity(_ opacity: Double) -> some View { boxed(Opacity(value: opacity)) }
    public func hidden() -> some View { boxed(Hidden()) }
    public func clipShape<S: Shape>(_ shape: S, style: FillStyle = FillStyle()) -> some View { boxed(Clip(shape: shape)) }
    public func clipped(antialiased: Bool = false) -> some View { boxed(Clip(shape: Rectangle())) }
    public func cornerRadius(_ radius: CGFloat) -> some View { clipShape(.rect(cornerRadius: radius)) }
    public func blendMode(_ mode: BlendMode) -> some View { boxed(Blend(mode: mode.sd)) }
    public func compositingGroup() -> some View { boxed(Blend(mode: 0)) }
    public func shadow(color: Color = Color(white: 0, opacity: 0.33), radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0) -> some View { boxed(Shadow(color: color, radius: radius, offset: CGSize(width: x, height: y))) }
    public func background<V: View>(alignment: Alignment = .center, @ViewBuilder content: () -> V) -> some View { Layered(content: self, other: content(), alignment: alignment, isUnder: true) }
    public func background<V: View>(_ view: V, alignment: Alignment = .center) -> some View { Layered(content: self, other: view, alignment: alignment, isUnder: true) }
    @_disfavoredOverload public func background<S: ShapeStyle>(_ style: S, ignoresSafeAreaEdges edges: Edge.Set = .all) -> some View { boxed(Filled(style: style, shape: Rectangle())) }
    public func background<S: ShapeStyle, T: Shape>(_ style: S, in shape: T, fillStyle: FillStyle = FillStyle()) -> some View { boxed(Filled(style: style, shape: shape)) }
    public func overlay<V: View>(alignment: Alignment = .center, @ViewBuilder content: () -> V) -> some View { Layered(content: self, other: content(), alignment: alignment, isUnder: false) }
    public func overlay<V: View>(_ view: V, alignment: Alignment = .center) -> some View { Layered(content: self, other: view, alignment: alignment, isUnder: false) }
    public func mask<V: View>(alignment: Alignment = .center, @ViewBuilder _ mask: () -> V) -> some View { MaskedView(content: self, mask: mask()) }
    public func layoutPriority(_ value: Double) -> some View { boxed(Trait(path: \.priority, value: value, changesLayout: true)) }
    public func zIndex(_ value: Double) -> some View { boxed(Trait(path: \.zIndex, value: value, changesLayout: false)) }
    public func tag<V: Hashable>(_ tag: V) -> some View { boxed(Trait(path: \.tag, value: AnyHashable(tag), changesLayout: false)) }
    public func listRowInsets(_ insets: EdgeInsets?) -> some View { boxed(Trait(path: \.rowInsets, value: insets ?? EdgeInsets(), changesLayout: true)) }
    public func listRowSeparator(_ visibility: Visibility) -> some View { boxed(Trait(path: \.hidesSeparator, value: visibility == .hidden, changesLayout: false)) }
    public func allowsHitTesting(_ isOn: Bool) -> some View { boxed(HitTesting(isOn: isOn)) }
    public func contentShape<S: Shape>(_ shape: S, eoFill: Bool = false) -> some View { boxed(ContentShape(shape: shape)) }
    public func id<ID: Hashable>(_ id: ID) -> some View { IdentifiedView(content: self, id: id) }
    public func disabled(_ isDisabled: Bool) -> some View { surrounded(Disabled(isDisabled: isDisabled)) }
    public func controlSize(_ size: ControlSize) -> some View { environment(\.controlSize, size) }
    public func labelsHidden() -> some View { environment(\.hidesLabels, true) }
    public func ignoresSafeArea(_ regions: SafeAreaRegions = .all, edges: Edge.Set = .all) -> some View { observed(IgnoredTop(isTop: edges.contains(.top))) }
}
public struct SafeAreaRegions: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }; public static let container = Self(rawValue: 1), keyboard = Self(rawValue: 2), all: Self = [.container, .keyboard] }
public enum Visibility: Hashable, Sendable { case automatic, visible, hidden }
struct Disabled: EnvironmentChange { let isDisabled: Bool; func change(_ env: inout EnvironmentValues) { if isDisabled, env.isEnabled { env.isEnabled = false } } }

struct MaskedView<Content: View, Mask: View>: PrimitiveView {
    let content: Content, mask: Mask
    func makeElement(_ context: ElementContext) -> ViewElement<Self> { MaskedElement(self, context) }
}
final class MaskedElement<Content: View, Mask: View>: ViewElement<MaskedView<Content, Mask>> {
    private let box: MaskHolder
    override init(_ view: MaskedView<Content, Mask>, _ context: ElementContext) {
        box = MaskHolder(context.host)
        super.init(view, context)
        content = Content._make(view.content, in: self.context()); mask = Mask._make(view.mask, in: self.context())
        fill()
    }
    private var content: ViewElement<Content>!, mask: ViewElement<Mask>!
    private func fill() { box.masks = mask.boxes.count; box.setChildren(content.boxes + mask.boxes) }
    override var boxes: [Box] { [box] }
    override func boxesChanged() { if content != nil, mask != nil { fill() } }
    override func update(_ new: MaskedView<Content, Mask>, _ env: EnvironmentValues) { super.update(new, env); content.update(new.content, env); mask.update(new.mask, env) }
    override func unmount() { super.unmount(); content.unmount(); mask.unmount() }
}
