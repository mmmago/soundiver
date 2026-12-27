import Foundation
import SDPlatform

// MARK: Scroll views

public enum ScrollIndicatorVisibility: Sendable { case automatic, visible, hidden, never }
public struct ScrollBounceBehavior: Sendable { public static let automatic = Self(), basedOnSize = Self(), always = Self() }
enum ScrollKeys {
    struct Indicators: EnvironmentKey { static var defaultValue: Bool { true } }
    struct Background: EnvironmentKey { static var defaultValue: Bool { true } }
}
extension EnvironmentValues {
    var showsIndicators: Bool { get { self[ScrollKeys.Indicators.self] } set { self[ScrollKeys.Indicators.self] = newValue } }
    var showsScrollBackground: Bool { get { self[ScrollKeys.Background.self] } set { self[ScrollKeys.Background.self] = newValue } }
}
extension View {
    public func scrollIndicators(_ visibility: ScrollIndicatorVisibility, axes: Axis.Set = [.vertical, .horizontal]) -> some View { environment(\.showsIndicators, visibility != .never && visibility != .hidden) }
    public func scrollBounceBehavior(_ behavior: ScrollBounceBehavior, axes: Axis.Set = [.vertical]) -> some View { self }
    public func scrollContentBackground(_ visibility: Visibility) -> some View { environment(\.showsScrollBackground, visibility != .hidden) }
    public func scrollDisabled(_ isDisabled: Bool) -> some View { self }
}

/// Shows a part of its only child, which is moved by the wheel, the thumbs or the app.
class ScrollBox: Box, Scrolling, Clipping, Animating {
    var axes: Axis.Set = .vertical, showsThumbs = true
    /// Covered at the bottom: the end of the content goes above it.
    var bottomInset: CGFloat = 0 { didSet { if bottomInset != oldValue { invalidate() } } }
    private(set) var offset = CGPoint.zero
    private var smooth = SmoothScroll(), grabbed: Axis?
    /// To be shown once it's laid out.
    var wanted: (() -> CGRect?)?
    override init(_ host: HostView) { super.init(host); host.thumbed[ObjectIdentifier(self)] = self }
    override func removed() { super.removed(); host.thumbed[ObjectIdentifier(self)] = nil }
    private func thumbs(at p: CGPoint?) -> [Bool] { Axis.allCases.map { axis in p.flatMap { p in thumb(axis).map { $0.insetBy(dx: -2, dy: -2).contains(fromHost(p)) } } ?? false } }
    func mouseMoved(from former: CGPoint?) { if thumbs(at: former) != thumbs(at: host.mouse) { repaint() } }
    var content: Box? { children.first }

    private func inner(_ p: Proposal) -> Proposal { Proposal(width: axes.contains(.horizontal) ? nil : p.width, height: axes.contains(.vertical) ? nil : p.height) }
    override func measure(_ p: Proposal) -> CGSize {
        let s = content?.fit(inner(p)) ?? .zero
        return CGSize(width: axes.contains(.horizontal) ? p.width.map { min($0, 10_000) } ?? s.width : s.width, height: axes.contains(.vertical) ? p.height.map { min($0, 10_000) } ?? s.height : s.height)
    }
    override func arrange(_ p: Proposal) {
        content?.place(.zero, inner(Proposal(size)))
        if let rect = wanted?() { wanted = nil; offset = shown(rect) }
        move(to: offset)
    }
    override var keepsSize: Bool { false }
    private func limited(_ p: CGPoint) -> CGPoint {
        let whole = content?.size ?? .zero
        return CGPoint(x: axes.contains(.horizontal) ? min(max(0, p.x), max(0, whole.width - size.width)) : 0, y: axes.contains(.vertical) ? min(max(0, p.y), max(0, whole.height + bottomInset - size.height)) : 0)
    }
    private func move(to p: CGPoint) {
        offset = limited(p)
        content?.origin = CGPoint(x: -offset.x, y: -offset.y)
        host.viewsMoved()
    }
    private func shown(_ r: CGRect) -> CGPoint {
        var o = offset
        if r.maxY > o.y + size.height - bottomInset { o.y = r.maxY - size.height + bottomInset }; if r.minY < o.y { o.y = r.minY }
        if r.maxX > o.x + size.width { o.x = r.maxX - size.width }; if r.minX < o.x { o.x = r.minX }
        return limited(o)
    }
    /// `rect` is in the content.
    func reveal(_ rect: CGRect) { smooth.stop(); move(to: shown(rect)); repaint() }
    func scroll(_ delta: CGPoint) -> Bool {
        var delta = delta
        // A wheel only turns one way: it does for those that only go sideways.
        if axes == .horizontal, delta.x == 0 { delta.x = delta.y }
        let from = smooth.target ?? offset, to = limited(CGPoint(x: from.x + delta.x, y: from.y + delta.y))
        guard to != from || smooth.target != nil else { return false }
        smooth.add(delta, from: offset, limit: limited)
        host.move(self)
        return true
    }
    func tick() -> Bool { guard let next = smooth.step(from: offset) else { return false }; move(to: next); repaint(); return smooth.target != nil }

    override func paint(in context: CGContext) {
        sd_context_save(context.sd)
        sd_context_clip_rect(context.sd, bounds.sd)
        super.paint(in: context)
        for axis in Axis.allCases { if let r = thumb(axis) { ScrollThumb.draw(r, isActive: grabbed == axis || thumbs(at: host.mouse)[axis == .horizontal ? 0 : 1], isVertical: axis == .vertical, in: context) } }
        sd_context_restore(context.sd)
    }
    func lets(_ p: CGPoint) -> Bool { bounds.contains(p) }
    private func thumb(_ axis: Axis) -> CGRect? {
        guard showsThumbs, axes.contains(axis == .vertical ? .vertical : .horizontal), let whole = content?.size else { return nil }
        let area = CGRect(x: 0, y: 0, width: size.width, height: size.height - bottomInset)
        return ScrollThumb.rect(position: offset[axis], visible: area.size[axis], whole: whole[axis], in: area, isVertical: axis == .vertical)
    }
    override func hit(_ p: CGPoint) -> Box? { !bounds.contains(p) ? nil : Axis.allCases.contains { thumb($0)?.contains(p) == true } ? self : super.hit(p) }
    override func shows(_ p: CGPoint) -> Bool { bounds.contains(p) }
    override func recognizers(at p: CGPoint) -> [Recognizer] {
        guard let axis = Axis.allCases.first(where: { thumb($0)?.contains(p) == true }), let start = thumb(axis) else { return [] }
        let grip = p[axis] - start.origin[axis]
        return [TrackRecognizer(self) { [weak self] p, phase in
            guard let self else { return }
            grabbed = phase == .ended ? nil : axis
            if phase == .moved, let whole = content?.size {
                let room = size[axis] - (axis == .vertical ? bottomInset : 0)
                var to = offset
                to[axis] = (p[axis] - grip) / max(1, room - start.size[axis]) * (whole[axis] - room)
                smooth.stop(); move(to: to)
            }
            repaint()
        }]
    }
}
public struct ScrollView<Content: View>: View {
    let axes: Axis.Set, content: Content
    @Environment(\.showsIndicators) private var showsIndicators
    public init(_ axes: Axis.Set = .vertical, showsIndicators: Bool = true, @ViewBuilder content: () -> Content) { self.axes = axes; self.content = content() }
    public var body: some View { Scroller(axes: axes, showsThumbs: showsIndicators, inside: axes == .horizontal ? AnyLayout(HStackLayout()) { content } : AnyLayout(VStackLayout()) { content }) }
}
struct Scroller<Inside: View>: ContainerView {
    let axes: Axis.Set, showsThumbs: Bool, inside: Inside
    func makeBox(_ host: HostView) -> ScrollBox { ScrollBox(host) }
    func update(_ box: ScrollBox, _ env: EnvironmentValues) { box.axes = axes; box.showsThumbs = showsThumbs }
}
/// Scrolls to one of the views in it.
@MainActor public struct ScrollViewProxy {
    final class Place { weak var box: Box? }
    let place: Place
    public func scrollTo<ID: Hashable>(_ id: ID, anchor: UnitPoint? = nil) {
        // Once it's there: it may have just been added.
        Updates.after { [place] in
            guard let scroll = place.box?.first(ScrollBox.self) else { return }
            scroll.wanted = { [weak scroll] in
                guard let scroll, let target = scroll.first(where: { $0.identity == AnyHashable(id) }) else { return nil }
                let f = target.frameInHost, o = scroll.fromHost(f.origin)
                return CGRect(x: o.x + scroll.offset.x, y: o.y + scroll.offset.y, width: f.width, height: f.height)
            }
            scroll.invalidate()
        }
    }
}
public struct ScrollViewReader<Content: View>: View {
    let content: (ScrollViewProxy) -> Content
    @State private var place = ScrollViewProxy.Place()
    public init(@ViewBuilder content: @escaping (ScrollViewProxy) -> Content) { self.content = content }
    public var body: some View { content(ScrollViewProxy(place: place)).boxed(Remembered(place: place)) }
}
struct Remembered: BoxModifier { let place: ScrollViewProxy.Place
    func make(_ host: HostView) -> TraitBox { TraitBox(host) }
    func apply(to box: TraitBox, _ env: EnvironmentValues) { place.box = box }
}
extension Box {
    func first(where test: (Box) -> Bool) -> Box? { if test(self) { return self }; for child in children { if let found = child.first(where: test) { return found } }; return nil }
    func first<B: Box>(_: B.Type) -> B? { first { $0 is B } as? B }
    /// What it, or one in it, says of itself.
    func deepTrait<T>(_ path: KeyPath<Traits, T?>) -> T? { trait(path) ?? children.lazy.compactMap { $0.deepTrait(path) }.first }
}

/// A bar over the end of a list, which scrolls behind it.
final class InsetBox: ModifierBox {
    var edge = VerticalEdge.bottom, spacing: CGFloat = 0
    override func measure(_ p: Proposal) -> CGSize { content.fit(p) }
    override func arrange(_ p: Proposal) {
        let q = Proposal(width: size.width), bar = secondary.reduce(CGFloat(0)) { $0 + $1.fit(q).height }, scroll = edge == .bottom ? content.first(ScrollBox.self) : nil
        var y = edge == .bottom ? size.height - bar : 0
        for box in secondary { box.place(CGPoint(x: (size.width - box.fit(q).width) / 2, y: y), q); y += box.size.height }
        if let scroll { scroll.bottomInset = bar + spacing; content.place(.zero, p) } else { content.place(CGPoint(x: 0, y: edge == .top ? bar + spacing : 0), Proposal(width: p.width, height: p.height.map { max(0, $0 - bar - spacing) })) }
    }
}
struct BarInset<Content: View, Bar: View>: PrimitiveView {
    let content: Content, bar: Bar, edge: VerticalEdge, spacing: CGFloat
    func makeElement(_ context: ElementContext) -> ViewElement<Self> { InsetElement(self, context) }
}
final class InsetElement<Content: View, Bar: View>: ViewElement<BarInset<Content, Bar>> {
    private let box: InsetBox
    private var content: ViewElement<Content>!, bar: ViewElement<Bar>!
    override init(_ view: BarInset<Content, Bar>, _ context: ElementContext) {
        box = InsetBox(context.host); box.edge = view.edge; box.spacing = view.spacing
        super.init(view, context)
        content = Content._make(view.content, in: self.context()); bar = Bar._make(view.bar, in: self.context())
        fill()
    }
    private func fill() { box.secondary = bar.boxes; box.setChildren(content.boxes.prefix(1) + bar.boxes) }
    override var boxes: [Box] { [box] }
    override func boxesChanged() { if content != nil, bar != nil { fill() } }
    override func update(_ new: BarInset<Content, Bar>, _ env: EnvironmentValues) { super.update(new, env); content.update(new.content, env); bar.update(new.bar, env) }
    override func unmount() { super.unmount(); content.unmount(); bar.unmount() }
}
extension View {
    public func safeAreaBarInset<V: View>(edge: VerticalEdge, alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> V) -> some View { BarInset(content: self, bar: content(), edge: edge, spacing: spacing ?? 8) }
    public func safeAreaInset<V: View>(edge: VerticalEdge, alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> V) -> some View { BarInset(content: self, bar: content(), edge: edge, spacing: spacing ?? 8) }
}

// MARK: Rows

enum RowMode: Equatable, Sendable { case none, sidebar, plain, bordered, form
    var isList: Bool { self == .sidebar || self == .plain || self == .bordered }
    var insets: EdgeInsets { switch self { case .none: EdgeInsets(); case .sidebar: EdgeInsets(top: 4, leading: 18, bottom: 4, trailing: 14); case .form: EdgeInsets(top: 9, leading: 12, bottom: 9, trailing: 12); default: EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12) } }
    var least: CGFloat { switch self { case .sidebar: 28; case .form: 38; case .none: 0; default: 26 } }
}
struct RowModeKey: EnvironmentKey { static var defaultValue: RowMode { .none } }
extension EnvironmentValues { var rowMode: RowMode { get { self[RowModeKey.self] } set { self[RowModeKey.self] = newValue } } }

/// Lines one under the other, as a list or a form shows them.
class RowsBox: Box {
    var mode = RowMode.none { didSet { if mode != oldValue { invalidate() } } }
    /// Of each child, in its space, the whole width: a section has its own rows.
    private(set) var rows: [(box: Box, frame: CGRect, isSection: Bool)] = []
    /// Its first ones.
    var headers: Int { 0 }
    var footers: Int { 0 }
    private func section(_ box: Box) -> SectionBox? { box.core as? SectionBox }
    private func insets(_ box: Box, _ index: Int) -> EdgeInsets {
        if index < headers { return mode == .form ? EdgeInsets(top: 0, leading: 12, bottom: 8, trailing: 12) : EdgeInsets(top: mode == .sidebar ? 14 : 8, leading: mode == .sidebar ? 12 : 12, bottom: 4, trailing: 12) }
        if index >= children.count - footers { return EdgeInsets(top: 8, leading: 12, bottom: 0, trailing: 12) }
        guard var own = box.deepTrait(\.rowInsets) else { return mode.insets }
        if mode == .sidebar { own.leading += 12; own.trailing += 12 }
        return own
    }
    private func lines(_ width: CGFloat?) -> [(proposal: Proposal, insets: EdgeInsets, height: CGFloat, isSection: Bool)] {
        children.enumerated().map { i, box in
            if section(box) != nil { let p = Proposal(width: width); return (p, EdgeInsets(), box.fit(p).height, true) }
            let e = insets(box, i), p = Proposal(width: width.map { max(0, $0 - e.leading - e.trailing) }), isOutside = i < headers || i >= children.count - footers
            return (p, e, max(isOutside ? 0 : mode.least, box.fit(p).height + e.top + e.bottom), false)
        }
    }
    private func gap(_ i: Int, _ all: [(proposal: Proposal, insets: EdgeInsets, height: CGFloat, isSection: Bool)]) -> CGFloat {
        guard i > 0 else { return 0 }
        if mode == .form, all[i].isSection || all[i - 1].isSection { return 20 }
        return mode == .none ? 8 : 0
    }
    override func measure(_ p: Proposal) -> CGSize {
        let all = lines(p.width)
        return CGSize(width: p.width ?? zip(children, all).map { $0.fit($1.proposal).width + $1.insets.leading + $1.insets.trailing }.max() ?? 0, height: all.indices.reduce(0) { $0 + all[$1].height + gap($1, all) })
    }
    override func arrange(_ p: Proposal) {
        let all = lines(size.width)
        var y: CGFloat = 0
        rows = []
        for (i, (box, line)) in zip(children, all).enumerated() {
            y += gap(i, all)
            let own = box.fit(line.proposal), room = line.height - line.insets.top - line.insets.bottom
            box.place(CGPoint(x: line.insets.leading, y: y + line.insets.top + max(0, room - own.height) / 2), line.proposal)
            rows.append((box, CGRect(x: 0, y: y, width: size.width, height: line.height), line.isSection))
            y += line.height
        }
    }
    var list: ListBox? { ancestor(ListBox.self) }
    /// Those that can be chosen or moved.
    var plainRows: [(box: Box, frame: CGRect)] { rows.enumerated().filter { $0.offset >= headers && $0.offset < rows.count - footers && !$0.element.isSection }.map { ($0.element.box, $0.element.frame) } }
    override func paint(in context: CGContext) {
        if mode == .form, let first = plainRows.first, let last = plainRows.last {
            var path = PathElements()
            path.rounded(CGRect(x: 0, y: first.frame.minY, width: size.width, height: last.frame.maxY - first.frame.minY), (10, 10, 10, 10))
            context.fill(path, evenOdd: false, color: NSColor.labelColor.withAlphaComponent(0.045).resolved())
            for row in plainRows.dropLast() { sd_fill_rect(context.sd, SDRect(x: 12, y: row.frame.maxY - 0.5, width: size.width - 24, height: 1), NSColor.separatorColor.resolved()) }
        }
        let list = list, clip = CGRect(sd_visible_rect(context.sd))
        for (i, row) in rows.enumerated() where row.frame.maxY >= clip.minY && row.frame.minY <= clip.maxY {
            guard mode.isList, !row.isSection, i >= headers, let list else { row.box.paintPlaced(in: context); continue }
            list.paintRow(row.box, row.frame, mode, context)
            if mode != .sidebar, i < rows.count - 1, row.box.deepTrait(\.hidesSeparator) != true { sd_fill_rect(context.sd, SDRect(x: 12, y: row.frame.maxY - 0.5, width: size.width - 24, height: 1), NSColor.separatorColor.resolved()) }
        }
    }
    /// All the lines in it, in its space.
    func everyRow() -> [(box: Box, frame: CGRect)] {
        rows.enumerated().flatMap { i, row -> [(box: Box, frame: CGRect)] in
            if row.isSection, let inner = section(row.box) { let o = row.frame.origin; return inner.everyRow().map { ($0.box, $0.frame.offsetBy(dx: o.x, dy: o.y)) } }
            return i >= headers && i < rows.count - footers ? [(row.box, row.frame)] : []
        }
    }
}
final class SectionBox: RowsBox {
    var headerCount = 0, footerCount = 0
    override var headers: Int { headerCount }
    override var footers: Int { footerCount }
    var content: [Box] { Array(children[headerCount..<(children.count - footerCount)]) }
    override func menuItems() -> [NSMenuItem] { menuItems { $0.menuItems() } }
    func menuItems(_ make: (Box) -> [NSMenuItem]) -> [NSMenuItem] {
        let title = children[..<headerCount].map(\.words).joined(separator: " "), inside = content.flatMap(make)
        guard !inside.isEmpty else { return [] }
        return (title.isEmpty ? [.separator()] : [.sectionHeader(title: title)]) + inside
    }
}
public struct Section<Header: View, Content: View, Footer: View>: PrimitiveView {
    let header: Header, content: Content, footer: Footer
    public init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header, @ViewBuilder footer: () -> Footer) { self.content = content(); self.header = header(); self.footer = footer() }
    func makeElement(_ context: ElementContext) -> ViewElement<Self> { SectionElement(self, context) }
}
extension Section where Footer == EmptyView { public init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header) { self.init(content: content, header: header) { EmptyView() } } }
extension Section where Header == EmptyView { public init(@ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) { self.init(content: content, header: { EmptyView() }, footer: footer) } }
extension Section where Header == EmptyView, Footer == EmptyView { public init(@ViewBuilder content: () -> Content) { self.init(content: content, header: { EmptyView() }) { EmptyView() } } }
extension Section where Header == Text, Footer == EmptyView {
    public init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) { self.init(content: content, header: { Text(title) }) { EmptyView() } }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) { self.init(content: content, header: { Text(title) }) { EmptyView() } }
}
final class SectionElement<Header: View, Content: View, Footer: View>: ViewElement<Section<Header, Content, Footer>> {
    private let box: SectionBox
    private var header: ViewElement<Header>!, content: ViewElement<Content>!, footer: ViewElement<Footer>!
    override init(_ view: Section<Header, Content, Footer>, _ context: ElementContext) {
        box = SectionBox(context.host)
        super.init(view, context)
        header = Header._make(view.header, in: self.context(outside)); content = Content._make(view.content, in: self.context()); footer = Footer._make(view.footer, in: self.context(below))
        fill()
    }
    private var outside: EnvironmentValues {
        var e = env
        if e.isMenu { e.isMenu = false; return e }
        e.isForm = false
        e.font = e.rowMode == .form ? .headline : .system(size: 11, weight: .semibold)
        if e.rowMode != .form { e.foregroundBase = Fill(.secondary) }
        return e
    }
    private var below: EnvironmentValues {
        var e = outside
        if env.rowMode == .form { e.font = .subheadline }
        return e
    }
    private func fill() { box.mode = env.isMenu ? .none : env.rowMode; box.headerCount = header.boxes.count; box.footerCount = footer.boxes.count; box.setChildren(header.boxes + content.boxes + footer.boxes) }
    override var boxes: [Box] { [box] }
    override func boxesChanged() { if footer != nil { fill() } }
    override func update(_ new: Section<Header, Content, Footer>, _ env: EnvironmentValues) { super.update(new, env); let e = outside; header.update(new.header, e); content.update(new.content, env); footer.update(new.footer, e); fill() }
    override func unmount() { super.unmount(); header.unmount(); content.unmount(); footer.unmount() }
}

// MARK: Form

public struct FormStyle: Sendable { public static let grouped = Self(), automatic = Self(), columns = Self() }
public struct Form<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View { Scroller(axes: .vertical, showsThumbs: true, inside: FormRows(inside: content).environment(\.isForm, true).environment(\.rowMode, .form).padding(20)) }
}
/// The lines that aren't in a section are in one of their own.
struct FormRows<Inside: View>: ContainerView {
    let inside: Inside
    func makeBox(_ host: HostView) -> RowsBox { let box = RowsBox(host); box.mode = .form; return box }
    func update(_ box: RowsBox, _ env: EnvironmentValues) {}
}
extension View { public func formStyle(_ style: FormStyle) -> some View { self } }

// MARK: List

public struct ListStyle: Equatable, Sendable { let mode: RowMode; public static let automatic = Self(mode: .plain), plain = Self(mode: .plain), sidebar = Self(mode: .sidebar), bordered = Self(mode: .bordered), inset = Self(mode: .plain) }
struct ListStyleKey: EnvironmentKey { static var defaultValue: ListStyle { .automatic } }
extension EnvironmentValues { var listStyle: ListStyle { get { self[ListStyleKey.self] } set { self[ListStyleKey.self] = newValue } } }
public struct ListItemTint: Sendable { public static func fixed(_ color: Color) -> Self { Self() }; public static let monochrome = Self() }

/// Has the keyboard for a list. A table, as macOS's lists are for whoever asks which view has it.
final class ListKeys: NSTableView {
    weak var list: ListBox?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {}
    override func render(in context: CGContext) {}
    override func becomeFirstResponder() -> Bool { list?.focusChanged(); return true }
    override func resignFirstResponder() -> Bool { let list = list; Task { @MainActor in list?.focusChanged() }; return true }
    override func keyDown(with event: NSEvent) {
        switch event.specialKey { case .upArrow?: if list?.step(-1) == true { return }; case .downArrow?: if list?.step(1) == true { return }; default: break }
        nextResponder?.keyDown(with: event)
    }
}
final class ListBox: ScrollBox {
    var isChosen: ((AnyHashable) -> Bool)?, choose: (([AnyHashable]) -> Void)?, takesSeveral = false, mode = RowMode.plain, showsBackground = true, tint: Fill?
    let keys = ListKeys(frame: .zero)
    /// Where a ⇧-click starts from: the last line clicked without it.
    private var anchor: AnyHashable?
    private var moving: (row: Box, place: ForEachPlace, y: CGFloat, grip: CGFloat, to: Int)?
    override init(_ host: HostView) { super.init(host); keys.list = self; host.addSubview(keys) }
    override func removed() { super.removed(); keys.removeFromSuperview() }
    private var rowsBox: RowsBox? { first(RowsBox.self) }
    private var isFocused: Bool { host.window?.firstResponder === keys && host.window?.isKeyWindow == true }
    func focusChanged() { tellRows(); repaint() }
    override func measure(_ p: Proposal) -> CGSize { let s = super.measure(p); return CGSize(width: p.width ?? max(s.width, 200), height: p.height ?? s.height) }
    override func placed() { super.placed(); tellRows() }
    private func isOn(_ row: Box) -> Bool { row.deepTrait(\.tag).flatMap { isChosen?($0) } ?? false }
    /// The backgrounds of the rows follow what is chosen.
    func tellRows() { let focused = isFocused; for row in rowsBox?.everyRow() ?? [] { row.box.deepTrait(\.rowBackground)?.show(isOn(row.box) && focused ? .increased : .standard) } }

    override func paint(in context: CGContext) {
        if showsBackground, mode != .sidebar { sd_fill_rect(context.sd, bounds.sd, NSColor.textBackgroundColor.resolved()) }
        super.paint(in: context)
        if mode == .bordered { var p = PathElements(); p.rect(bounds.insetBy(dx: 0.5, dy: 0.5)); context.stroke(p, width: 1, color: NSColor.separatorColor.resolved()) }
    }
    func paintRow(_ row: Box, _ frame: CGRect, _ mode: RowMode, _ context: CGContext) {
        let on = isOn(row), area = mode == .sidebar ? frame.insetBy(dx: 10, dy: 0) : frame.insetBy(dx: 5, dy: 0)
        if let background = row.deepTrait(\.rowBackground) {
            background.box?.place(frame.origin, Proposal(frame.size))
            background.box?.paintPlaced(in: context)
        }
        if on {
            var path = PathElements()
            path.rounded(area, (6, 6, 6, 6))
            if row.deepTrait(\.rowBackground) == nil || !isFocused { context.fill(path, evenOdd: false, color: isFocused ? (tint ?? Fill(.accentColor)).sd : NSColor.unemphasizedSelectedContentBackgroundColor.resolved()) }
        }
        func body() { row.paintPlaced(in: context) }
        if let moving, moving.row === row {
            sd_context_begin_layer(context.sd, 0.85, 0)
            let before = sd_context_transform(context.sd)
            context.translateBy(x: 0, y: moving.y - moving.grip - frame.minY)
            body()
            sd_context_set_transform(context.sd, before)
            sd_context_end_layer(context.sd)
        } else if on, isFocused { NSAppearance.dark.performAsCurrentDrawingAppearance { body() } } else { body() }
        if let moving, moving.to == row.moved?.index ?? -1 { sd_fill_rect(context.sd, SDRect(x: area.minX, y: frame.minY - 1, width: area.width, height: 2), (tint ?? Fill(.accentColor)).sd) }
        if let moving, let place = row.moved, moving.to == place.count, place.index == place.count - 1 { sd_fill_rect(context.sd, SDRect(x: area.minX, y: frame.maxY - 1, width: area.width, height: 2), (tint ?? Fill(.accentColor)).sd) }
    }

    /// From its space to that of its rows.
    private func inRows(_ p: CGPoint) -> CGPoint { rowsBox?.fromHost(toHost(p)) ?? p }
    private func row(at p: CGPoint) -> (box: Box, frame: CGRect)? { let q = inRows(p); return rowsBox?.everyRow().first { $0.frame.contains(q) } }
    override func recognizers(at p: CGPoint) -> [Recognizer] {
        let own = super.recognizers(at: p)
        guard own.isEmpty, let row = row(at: p) else { return own }
        return [RowRecognizer(self, row.box)]
    }
    /// Alone, or where the list takes several: one more or one less with Ctrl, up to there with ⇧, and both to add those up to there.
    fileprivate func pressed(_ row: Box, _ flags: NSEvent.ModifierFlags) {
        guard let choose, let tag = row.deepTrait(\.tag) else { return }
        let all = rowsBox?.everyRow().compactMap { $0.box.deepTrait(\.tag) } ?? [], chosen = all.filter { isChosen?($0) == true }
        if takesSeveral, flags.contains(.shift), let to = all.firstIndex(of: tag), let from = (anchor.flatMap(all.firstIndex) ?? all.firstIndex { isChosen?($0) == true }) {
            let range = Array(all[min(from, to)...max(from, to)])
            choose(flags.contains(.command) ? chosen + range.filter { !chosen.contains($0) } : range)
        } else {
            anchor = tag
            choose(!takesSeveral || !flags.contains(.command) ? [tag] : chosen.contains(tag) ? chosen.filter { $0 != tag } : chosen + [tag])
        }
        host.window?.makeFirstResponder(keys)
    }
    fileprivate func drag(_ row: Box, from start: CGPoint, to p: CGPoint) -> Bool {
        guard let place = row.moved, let all = rowsBox?.everyRow(), let frame = all.first(where: { $0.box === row })?.frame else { return false }
        let y = inRows(fromHost(p)).y, grip = inRows(fromHost(start)).y - frame.minY
        let to = all.first { $0.box.moved != nil && $0.frame.midY > y }?.box.moved?.index ?? place.count
        moving = (row, place, y, grip, to)
        repaint()
        return true
    }
    fileprivate func dropped() { if let m = moving { moving = nil; repaint(); if m.to != m.place.index, m.to != m.place.index + 1 { m.place.move(IndexSet(integer: m.place.index), m.to) } } }
    fileprivate func dragCancelled() { moving = nil; repaint() }
    /// Up and down.
    func step(_ by: Int) -> Bool {
        guard let choose, let all = rowsBox?.everyRow().filter({ $0.box.deepTrait(\.tag) != nil }), !all.isEmpty else { return false }
        let now = by < 0 ? all.firstIndex { isOn($0.box) } : all.lastIndex { isOn($0.box) }, next = min(all.count - 1, max(0, now.map { $0 + by } ?? 0)), tag = all[next].box.deepTrait(\.tag)!
        anchor = tag
        choose([tag])
        reveal(all[next].frame)
        return true
    }
}
/// A click on a line of a list chooses it, a drag moves it.
private final class RowRecognizer: Recognizer {
    private weak var row: Box?
    private var start = CGPoint.zero, isDragging = false
    private var list: ListBox? { box as? ListBox }
    init(_ list: ListBox, _ row: Box) { self.row = row; super.init(list); isSimultaneous = true }
    override func down(_ p: CGPoint, _ event: NSEvent) -> Bool { start = p; if let row { list?.pressed(row, event.modifierFlags) }; return false }
    override func moved(_ p: CGPoint, _ event: NSEvent) -> Bool {
        guard isDragging || hypot(p.x - start.x, p.y - start.y) > 5, let row else { return false }
        isDragging = list?.drag(row, from: start, to: p) ?? false
        return isDragging
    }
    override func up(_ p: CGPoint, _ event: NSEvent) -> Bool { if isDragging { list?.dropped() }; return isDragging }
    override func cancel() { if isDragging { list?.dragCancelled() } }
}
extension ListBox: MenuOwner {
    /// Beside the text of a line, the menu is that of the line.
    func contextMenu(at p: CGPoint) -> NSMenu? { row(at: fromHost(p))?.box.first(ContextMenuBox.self)?.contextMenu(at: p) }
}
struct ListRows<Inside: View>: ContainerView {
    let inside: Inside, mode: RowMode
    func makeBox(_ host: HostView) -> RowsBox { RowsBox(host) }
    func update(_ box: RowsBox, _ env: EnvironmentValues) { box.mode = mode }
}
struct ListView<Inside: View>: ContainerView {
    let inside: Inside, mode: RowMode, isChosen: ((AnyHashable) -> Bool)?, choose: (([AnyHashable]) -> Void)?, takesSeveral: Bool
    func makeBox(_ host: HostView) -> ListBox { ListBox(host) }
    func update(_ box: ListBox, _ env: EnvironmentValues) { box.isChosen = isChosen; box.choose = choose; box.takesSeveral = takesSeveral; box.mode = mode; box.showsBackground = env.showsScrollBackground; box.showsThumbs = env.showsIndicators; box.tint = env.tint; box.tellRows(); box.repaint() }
}
public struct List<Selection: Hashable, Content: View>: View {
    let selection: Binding<Selection>?, content: Content
    /// Whether a line is in what is chosen, and what is chosen with these ones.
    private var isIn: (Selection, AnyHashable) -> Bool = { ($1.base as? Selection) == $0 }, made: ([AnyHashable]) -> Selection? = { $0.first?.base as? Selection }, takesSeveral = false
    @Environment(\.listStyle) private var style
    private var rows: some View { ListRows(inside: content, mode: style.mode).padding(.vertical, style.mode == .sidebar ? 8 : 4).environment(\.rowMode, style.mode).environment(\.isForm, false) }
    public var body: some View {
        // Read here, so that the list is told when it changes.
        let now = selection?.wrappedValue, selection = selection, isIn = isIn, made = made
        ListView(inside: rows, mode: style.mode, isChosen: now.map { now in { isIn(now, $0) } }, choose: selection.map { selection in { if let new = made($0) { selection.wrappedValue = new } } }, takesSeveral: takesSeveral)
    }
}
extension List {
    public init<V: Hashable>(selection: Binding<V?>, @ViewBuilder content: () -> Content) where Selection == V? { self.selection = selection; self.content = content() }
    public init<V: Hashable>(selection: Binding<Set<V>>, @ViewBuilder content: () -> Content) where Selection == Set<V> {
        self.selection = selection
        self.content = content()
        isIn = { chosen, tag in (tag.base as? V).map(chosen.contains) == true }
        made = { Set($0.compactMap { $0.base as? V }) }
        takesSeveral = true
    }
    /// Swift would choose it for a set too, whose lines would never be found in it.
    @_disfavoredOverload public init(selection: Binding<Selection>, @ViewBuilder content: () -> Content) { self.selection = selection; self.content = content() }
}
extension List where Selection == Never? { public init(@ViewBuilder content: () -> Content) { selection = nil; self.content = content() } }

/// What is behind a line, told whether the line is chosen in the list that has the keyboard.
@MainActor final class RowBackground {
    private let update: (BackgroundProminence) -> Void
    private var shown = BackgroundProminence.standard
    var box: Box?
    init(update: @escaping (BackgroundProminence) -> Void) { self.update = update }
    func show(_ new: BackgroundProminence) { if new != shown { shown = new; update(new) } }
}
struct RowBacked<Content: View, B: View>: PrimitiveView {
    let content: Content, background: B?
    func makeElement(_ context: ElementContext) -> ViewElement<Self> { RowBackedElement(self, context) }
}
final class RowBackedElement<Content: View, B: View>: ViewElement<RowBacked<Content, B>> {
    private var child: ViewElement<Content>!, back: ViewElement<B?>!, given: RowBackground!, prominence = BackgroundProminence.standard
    override init(_ view: RowBacked<Content, B>, _ context: ElementContext) {
        super.init(view, context)
        child = Content._make(view.content, in: self.context())
        back = (B?)._make(view.background, in: ElementContext(parent: DetachedElement(self, env), env: inner, host: host))
        given = RowBackground { [unowned self] in prominence = $0; back.update(self.view.background, inner) }
        mark()
    }
    private var inner: EnvironmentValues { var e = env; e.backgroundProminence = prominence; return e }
    private func mark() { given.box = back.boxes.first; for box in child.boxes { box.traits.rowBackground = given } }
    override var boxes: [Box] { child?.boxes ?? [] }
    override func boxesChanged() { mark(); super.boxesChanged() }
    override func update(_ new: RowBacked<Content, B>, _ env: EnvironmentValues) { super.update(new, env); child.update(new.content, env); back.update(new.background, inner); mark() }
    override func unmount() { super.unmount(); child.unmount(); back.unmount() }
}
extension View {
    public func listStyle(_ style: ListStyle) -> some View { environment(\.listStyle, style) }
    public func listRowBackground<V: View>(_ view: V?) -> some View { RowBacked(content: self, background: view) }
    public func listItemTint(_ tint: ListItemTint?) -> some View { self }
    public func badge(_ count: Int) -> some View { badge(count == 0 ? nil : Text(count, format: .number)) }
    public func badge(_ text: Text?) -> some View { HStack(spacing: 6) { self.frame(maxWidth: .infinity, alignment: .leading); if let text { text.monospacedDigit().foregroundStyle(.secondary).fixedSize() } } }
}

// MARK: Tabs

@MainActor protocol Tabbing { var title: Text { get }; var symbol: String { get }; var value: AnyHashable { get }; var shown: AnyView { get } }
public struct Tab<Value: Hashable, Content: View>: View, Tabbing {
    let title: Text, symbol: String, own: Value, content: () -> Content
    public init(_ title: LocalizedStringKey, systemImage: String, value: Value, @ViewBuilder content: @escaping () -> Content) { self.title = Text(title); symbol = systemImage; own = value; self.content = content }
    var value: AnyHashable { AnyHashable(own) }
    var shown: AnyView { AnyView(content()) }
    public var body: some View { content() }
}
@MainActor protocol Listing { var list: [any View] { get } }
extension TupleView: Listing { var list: [any View] { var all: [any View] = []; func add<V: View>(_ view: V) { all.append(view) }; repeat add(each content); return all } }
public struct TabView<Value: Hashable, Content: View>: View {
    @Binding var selection: Value
    let content: Content
    public init(selection: Binding<Value>, @ViewBuilder content: () -> Content) { _selection = selection; self.content = content() }
    private var tabs: [any Tabbing] { ((content as? any Listing)?.list ?? [content]).compactMap { $0 as? any Tabbing } }
    public var body: some View {
        let tabs = tabs, now = AnyHashable(selection)
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(tabs.indices, id: \.self) { i in
                    let tab = tabs[i], isOn = tab.value == now
                    Button { if let new = tab.value.base as? Value { selection = new } } label: {
                        VStack(spacing: 3) { Image(systemName: tab.symbol).font(.system(size: 17)); tab.title.font(.system(size: 11)).lineLimit(1) }
                            .foregroundStyle(isOn ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                            .padding(.horizontal, 10).frame(height: 46)
                            .background(isOn ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(6)
            Divider()
            if let tab = tabs.first(where: { $0.value == now }) { tab.shown.id(now) }
        }
    }
}

// MARK: Split views

/// Makes a host for each of the views of a split view.
@MainActor final class PaneMaker {
    static var next: PaneMaker?
    var panes: [(host: PaneView, element: Element)] = []
}
final class PaneView: HostView {
    func adopt(_ boxes: [Box]) { root.setChildren(boxes) }
    func limits(_ axis: Axis) -> NSSplitView.Limits {
        guard let box = root.children.first else { return .init() }
        func along(_ v: CGFloat?) -> CGFloat { var p = Proposal(bounds.size); p[axis] = v; return box.fit(p)[axis] }
        return .init(least: along(0), most: along(.infinity), ideal: along(nil), priority: box.trait(\.priority) ?? 0)
    }
}
struct SplitView<Content: View>: PrimitiveView {
    let axis: Axis, content: Content
    func makeElement(_ context: ElementContext) -> ViewElement<Self> { SplitElement(self, context) }
}
final class SplitElement<Content: View>: ViewElement<SplitView<Content>> {
    private let split = NSSplitView(frame: .zero), maker = PaneMaker()
    private var child: ViewElement<Content>!, box: ViewBox!, last: [NSSplitView.Limits] = []
    override init(_ view: SplitView<Content>, _ context: ElementContext) {
        super.init(view, context)
        split.isVertical = view.axis == .horizontal
        box = ViewBox(host, split)
        PaneMaker.next = maker
        child = Content._make(view.content, in: self.context())
        PaneMaker.next = nil
        let axis = view.axis
        split.limits = { ($0 as? PaneView)?.limits(axis) ?? .init() }
        for pane in maker.panes { pane.host.adopt(pane.element.boxes); pane.host.laidOut = { [weak self] in self?.paneLaidOut() } }
        split.setArranged(maker.panes.map(\.host))
        box.sizing = { [unowned self] p in
            let limits = maker.panes.map { $0.host.limits(axis) }, least = limits.reduce(CGFloat(limits.count - 1)) { $0 + $1.least }, ideal = limits.reduce(CGFloat(limits.count - 1)) { $0 + ($1.ideal ?? $1.least) }
            var across: CGFloat = 0
            for pane in maker.panes { if let b = pane.host.root.children.first { var q = Proposal(); q[axis.other] = p[axis.other]; across = max(across, b.fit(q)[axis.other]) } }
            var s = CGSize.zero
            s[axis] = p[axis].map { $0.isFinite ? max($0, least) : 10_000 } ?? ideal
            s[axis.other] = p[axis.other].map { $0.isFinite ? max($0, across > 9_999 ? 0 : 0) : 10_000 } ?? across
            return s
        }
    }
    private func paneLaidOut() {
        let now = maker.panes.map { $0.host.limits(view.axis) }
        guard now.count != last.count || zip(now, last).contains(where: { abs($0.least - $1.least) > 0.5 || $0.most != $1.most || $0.priority != $1.priority }) else { return }
        last = now
        split.needsLayout = true
    }
    override var boxes: [Box] { box.map { [$0] } ?? [] }
    override func boxesChanged() { for pane in maker.panes { pane.host.adopt(pane.element.boxes) } }
    override func update(_ new: SplitView<Content>, _ env: EnvironmentValues) { super.update(new, env); child.update(new.content, env) }
    override func unmount() { super.unmount(); child.unmount(); box.removed() }
}
public struct HSplitView<Content: View>: View { let content: Content; public init(@ViewBuilder content: () -> Content) { self.content = content() }; public var body: some View { SplitView(axis: .horizontal, content: content) } }
public struct VSplitView<Content: View>: View { let content: Content; public init(@ViewBuilder content: () -> Content) { self.content = content() }; public var body: some View { SplitView(axis: .vertical, content: content) } }
