import Foundation

/// How the boxes in one are placed.
@MainActor protocol Arrangement {
    func size(_ boxes: [Box], _ p: Proposal) -> CGSize
    func place(_ boxes: [Box], in size: CGSize, _ p: Proposal)
    /// That in which its spacers grow, and across which its dividers go.
    var axis: Axis? { get }
    func baseline(_ boxes: [Box], last: Bool) -> CGFloat?
}
extension Arrangement { func baseline(_ boxes: [Box], last: Bool) -> CGFloat? { nil } }

final class LayoutBox: Box {
    var arrangement: any Arrangement { didSet { give(); invalidate() } }
    init(_ host: HostView, _ arrangement: any Arrangement) { self.arrangement = arrangement; super.init(host) }
    override func setChildren(_ new: [Box]) { super.setChildren(new); give() }
    private func give() { for child in children { (child.core as? AxisReader)?.axis = arrangement.axis } }
    override func measure(_ p: Proposal) -> CGSize { arrangement.size(children, p) }
    override func arrange(_ p: Proposal) { arrangement.place(children, in: size, p) }
    override func baseline(last: Bool) -> CGFloat? { arrangement.baseline(children, last: last) }
    override func baseline(last: Bool, at p: Proposal) -> CGFloat? { children.lazy.compactMap { $0.baseline(last: last, at: p) }.first }
}
@MainActor protocol AxisReader: AnyObject { var axis: Axis? { get set } }

/// One after the other: the least flexible ones choose their size first, then the others share what is left.
struct Stack: Arrangement, Equatable {
    let direction: Axis, horizontal: HorizontalAlignment, vertical: VerticalAlignment, spacing: CGFloat?
    var axis: Axis? { direction }
    static let usualSpacing: CGFloat = 8

    /// Nothing between a spacer and what is next to it, as SwiftUI does without a spacing.
    private func gap(_ a: Box, _ b: Box) -> CGFloat { spacing ?? (a.core is SpacerBox || b.core is SpacerBox ? 0 : Self.usualSpacing) }
    private func gaps(_ boxes: [Box]) -> CGFloat { boxes.count > 1 ? zip(boxes, boxes.dropFirst()).reduce(0) { $0 + gap($1.0, $1.1) } : 0 }

    private func proposals(_ boxes: [Box], _ p: Proposal) -> [Proposal] {
        var across = Proposal(); across[direction.other] = p[direction.other]
        guard let whole = p[direction] else { return boxes.map { _ in across } }
        func with(_ length: CGFloat) -> Proposal { var q = across; q[direction] = length; return q }
        if whole == .infinity { return boxes.map { _ in with(.infinity) } }
        var result = boxes.map { _ in across }
        if boxes.count == 1 { return [with(whole)] }
        let least = boxes.map { $0.fit(with(0))[direction] }
        let flexibility = zip(boxes, least).map { $0.fit(with(.infinity))[direction] - $1 }
        // Spacers only take what the others leave.
        let priorities = boxes.map { $0.core is SpacerBox ? -.infinity : $0.trait(\.priority) ?? 0 }
        var rest = whole - gaps(boxes)
        for priority in Set(priorities).sorted(by: >) {
            var group = boxes.indices.filter { priorities[$0] == priority }
            // What those that come after need at least is kept for them.
            let kept = boxes.indices.reduce(CGFloat(0)) { priorities[$1] < priority ? $0 + least[$1] : $0 }
            var room = rest - kept
            group.sort { (flexibility[$0], $0) < (flexibility[$1], $1) }
            for (n, i) in group.enumerated() {
                let q = with(max(0, room / CGFloat(group.count - n)))
                result[i] = q
                room -= boxes[i].fit(q)[direction]
            }
            rest = room + kept
        }
        return result
    }
    private func lines(_ boxes: [Box], _ proposals: [Proposal], _ sizes: [CGSize]) -> [CGFloat]? {
        guard direction == .horizontal, vertical.line != 0 else { return nil }
        return boxes.indices.map { boxes[$0].baseline(last: vertical.line == 2, at: proposals[$0]) ?? sizes[$0].height }
    }
    func size(_ boxes: [Box], _ p: Proposal) -> CGSize {
        guard !boxes.isEmpty else { return .zero }
        let q = proposals(boxes, p), sizes = zip(boxes, q).map { $0.fit($1) }
        var all = CGSize.zero
        all[direction] = sizes.reduce(gaps(boxes)) { $0 + $1[direction] }
        if let lines = lines(boxes, q, sizes) {
            let above = lines.max() ?? 0
            all.height = above + (zip(sizes, lines).map { $0.height - $1 }.max() ?? 0)
        } else { all[direction.other] = sizes.map { $0[direction.other] }.max() ?? 0 }
        return all
    }
    func place(_ boxes: [Box], in size: CGSize, _ p: Proposal) {
        let q = proposals(boxes, p), sizes = zip(boxes, q).map { $0.fit($1) }, lines = lines(boxes, q, sizes), above = lines?.max() ?? 0
        var at: CGFloat = 0
        for i in boxes.indices {
            if i > 0 { at += gap(boxes[i - 1], boxes[i]) }
            let place = direction == .horizontal ? CGPoint(x: at, y: lines.map { above - $0[i] } ?? (size.height - sizes[i].height) * vertical.part) : CGPoint(x: (size.width - sizes[i].width) * horizontal.part, y: at)
            boxes[i].place(place, q[i])
            at += sizes[i][direction]
        }
    }
    func baseline(_ boxes: [Box], last: Bool) -> CGFloat? {
        let own = boxes.compactMap { b in b.baseline(last: last).map { $0 + b.origin.y } }
        return direction == .horizontal ? own.max() : last ? own.last : own.first
    }
}

/// On top of each other.
struct Pile: Arrangement, Equatable {
    let alignment: Alignment
    var axis: Axis? { nil }
    func size(_ boxes: [Box], _ p: Proposal) -> CGSize { boxes.reduce(CGSize.zero) { let s = $1.fit(p); return CGSize(width: max($0.width, s.width), height: max($0.height, s.height)) } }
    func place(_ boxes: [Box], in size: CGSize, _ p: Proposal) { for box in boxes { box.place(alignment.place(box.fit(p), in: size), p) } }
    func baseline(_ boxes: [Box], last: Bool) -> CGFloat? { boxes.lazy.compactMap { b in b.baseline(last: last).map { $0 + b.origin.y } }.first }
}

struct Arranged<Content: View, A: Arrangement & Equatable>: ContainerView {
    let arrangement: A, inside: Content
    func makeBox(_ host: HostView) -> LayoutBox { LayoutBox(host, arrangement) }
    func update(_ box: LayoutBox, _ env: EnvironmentValues) { if box.arrangement as? A != arrangement { box.arrangement = arrangement } }
}

public struct HStack<Content: View>: View {
    let arrangement: Stack, content: Content
    public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) { arrangement = Stack(direction: .horizontal, horizontal: .center, vertical: alignment, spacing: spacing); self.content = content() }
    public var body: some View { Arranged(arrangement: arrangement, inside: content) }
}
public struct VStack<Content: View>: View {
    let arrangement: Stack, content: Content
    public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) { arrangement = Stack(direction: .vertical, horizontal: alignment, vertical: .center, spacing: spacing); self.content = content() }
    public var body: some View { Arranged(arrangement: arrangement, inside: content) }
}
public typealias LazyHStack = HStack
public struct LazyVStack<Content: View>: View {
    let arrangement: Stack, content: Content
    public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) { arrangement = Stack(direction: .vertical, horizontal: alignment, vertical: .center, spacing: spacing); self.content = content() }
    /// As wide as it can.
    public var body: some View { Arranged(arrangement: arrangement, inside: content).frame(maxWidth: .infinity, alignment: Alignment(horizontal: arrangement.horizontal, vertical: .top)) }
}
public struct ZStack<Content: View>: View {
    let arrangement: Pile, content: Content
    public init(alignment: Alignment = .center, @ViewBuilder content: () -> Content) { arrangement = Pile(alignment: alignment); self.content = content() }
    public var body: some View { Arranged(arrangement: arrangement, inside: content) }
}

public struct HStackLayout: Sendable { let stack: Stack; public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil) { stack = Stack(direction: .horizontal, horizontal: .center, vertical: alignment, spacing: spacing) } }
public struct VStackLayout: Sendable { let stack: Stack; public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil) { stack = Stack(direction: .vertical, horizontal: alignment, vertical: .center, spacing: spacing) } }
/// One of the two: going from one to the other keeps the views.
@MainActor public struct AnyLayout {
    let stack: Stack
    public init(_ layout: HStackLayout) { stack = layout.stack }
    public init(_ layout: VStackLayout) { stack = layout.stack }
    public func callAsFunction<V: View>(@ViewBuilder _ content: () -> V) -> some View { Arranged(arrangement: stack, inside: content()) }
}

// MARK: Spacer, divider

final class SpacerBox: Box, AxisReader {
    var axis: Axis? { didSet { if axis != oldValue { invalidate() } } }
    var least: CGFloat = Stack.usualSpacing
    override func measure(_ p: Proposal) -> CGSize {
        func length(_ a: Axis) -> CGFloat { axis == nil || axis == a ? max(least, p[a] ?? least) : 0 }
        return CGSize(width: length(.horizontal), height: length(.vertical))
    }
    override func menuItems() -> [NSMenuItem] { [] }
}
public struct Spacer: LeafView {
    let least: CGFloat?
    public nonisolated init(minLength: CGFloat? = nil) { least = minLength }
    func makeBox(_ host: HostView) -> SpacerBox { SpacerBox(host) }
    func update(_ box: SpacerBox, _ env: EnvironmentValues) { let new = least ?? Stack.usualSpacing; if new != box.least { box.least = new; box.invalidate() } }
}
final class DividerBox: Box, AxisReader {
    var axis: Axis? { didSet { if axis != oldValue { invalidate() } } }
    override func measure(_ p: Proposal) -> CGSize { axis == .horizontal ? CGSize(width: 1, height: p.height ?? 10) : CGSize(width: p.width ?? 10, height: 1) }
    override func paint(in context: CGContext) { context.setFillColor(NSColor.separatorColor.cgColor); context.fill(bounds) }
    override func menuItems() -> [NSMenuItem] { [.separator()] }
}
public struct Divider: LeafView {
    public nonisolated init() {}
    func makeBox(_ host: HostView) -> DividerBox { DividerBox(host) }
    func update(_ box: DividerBox, _ env: EnvironmentValues) {}
}

// MARK: Grids

public struct GridRow<Content: View>: ContainerView {
    let alignment: VerticalAlignment?, inside: Content
    public init(alignment: VerticalAlignment? = nil, @ViewBuilder content: () -> Content) { self.alignment = alignment; inside = content() }
    func makeBox(_ host: HostView) -> GridRowBox { GridRowBox(host) }
    func update(_ box: GridRowBox, _ env: EnvironmentValues) { box.alignment = alignment }
}
/// Its cells are placed by the grid.
final class GridRowBox: Box {
    var alignment: VerticalAlignment?
    var columns: [(x: CGFloat, width: CGFloat)] = [], height: CGFloat = 0, horizontal = HorizontalAlignment.center, vertical = VerticalAlignment.center
    override func measure(_ p: Proposal) -> CGSize { CGSize(width: columns.last.map { $0.x + $0.width } ?? 0, height: height) }
    override func arrange(_ p: Proposal) {
        for (cell, column) in zip(children, columns) {
            let q = Proposal(width: column.width, height: height), s = cell.fit(q)
            cell.place(CGPoint(x: column.x + (column.width - s.width) * horizontal.part, y: (height - s.height) * (alignment ?? vertical).part), q)
        }
    }
}
struct GridArrangement: Arrangement, Equatable {
    let alignment: Alignment, across: CGFloat, down: CGFloat
    var axis: Axis? { .vertical }
    private func work(_ boxes: [Box]) -> (columns: [CGFloat], heights: [CGFloat]) {
        var columns: [CGFloat] = []
        for case let row as GridRowBox in boxes.map(\.core) { for (i, cell) in row.children.enumerated() { let w = cell.fit(.ideal).width; if i < columns.count { columns[i] = max(columns[i], w) } else { columns.append(w) } } }
        let heights = boxes.map { box in (box.core as? GridRowBox)?.children.map { $0.fit(.ideal).height }.max() ?? box.fit(.ideal).height }
        return (columns, heights)
    }
    private func give(_ boxes: [Box]) -> (width: CGFloat, heights: [CGFloat]) {
        let (columns, heights) = work(boxes)
        var x: CGFloat = 0
        let places = columns.map { w in defer { x += w + across }; return (x: x, width: w) }
        for (box, height) in zip(boxes, heights) {
            guard let row = box.core as? GridRowBox else { continue }
            if row.height != height || !row.columns.elementsEqual(places, by: ==) || row.horizontal != alignment.horizontal { row.columns = places; row.height = height; row.horizontal = alignment.horizontal; row.vertical = alignment.vertical; row.forgetSizes(upTo: box) }
        }
        return (places.last.map { $0.x + $0.width } ?? 0, heights)
    }
    func size(_ boxes: [Box], _ p: Proposal) -> CGSize { let g = give(boxes); return CGSize(width: g.width, height: g.heights.reduce(0, +) + down * CGFloat(max(0, boxes.count - 1))) }
    func place(_ boxes: [Box], in size: CGSize, _ p: Proposal) {
        let g = give(boxes)
        var y: CGFloat = 0
        for (box, height) in zip(boxes, g.heights) { box.place(CGPoint(x: 0, y: y), Proposal(width: g.width, height: height)); y += height + down }
    }
}
public struct Grid<Content: View>: View {
    let arrangement: GridArrangement, content: Content
    public init(alignment: Alignment = .center, horizontalSpacing: CGFloat? = nil, verticalSpacing: CGFloat? = nil, @ViewBuilder content: () -> Content) { arrangement = GridArrangement(alignment: alignment, across: horizontalSpacing ?? 8, down: verticalSpacing ?? 8); self.content = content() }
    public var body: some View { Arranged(arrangement: arrangement, inside: content) }
}
public struct GridItem: Equatable, Sendable {
    public enum Size: Equatable, Sendable { case fixed(CGFloat), flexible(minimum: CGFloat = 10, maximum: CGFloat = .infinity), adaptive(minimum: CGFloat, maximum: CGFloat = .infinity) }
    let size: Size, spacing: CGFloat?, alignment: Alignment?
    public init(_ size: Size = .flexible(), spacing: CGFloat? = nil, alignment: Alignment? = nil) { self.size = size; self.spacing = spacing; self.alignment = alignment }
}
struct VerticalGrid: Arrangement, Equatable {
    let items: [GridItem], spacing: CGFloat, alignment: HorizontalAlignment
    var axis: Axis? { .vertical }
    private func columns(_ width: CGFloat) -> [(x: CGFloat, width: CGFloat)] {
        if case .adaptive(let least, let most)? = items.first?.size {
            let gap = items[0].spacing ?? 8, count = max(1, Int((width + gap) / (least + gap))), each = min(most, (width - gap * CGFloat(count - 1)) / CGFloat(count))
            return (0..<count).map { (CGFloat($0) * (each + gap), each) }
        }
        let gaps = items.dropLast().reduce(CGFloat(0)) { $0 + ($1.spacing ?? 8) }, fixed = items.reduce(CGFloat(0)) { if case .fixed(let w) = $1.size { $0 + w } else { $0 } }
        let open = items.count { if case .fixed = $0.size { false } else { true } }, share = max(0, width - gaps - fixed) / CGFloat(max(1, open))
        var x: CGFloat = 0
        return items.map { item in let w: CGFloat = switch item.size { case .fixed(let w): w; case .flexible(let a, let b), .adaptive(let a, let b): min(max(share, a), b) }; defer { x += w + (item.spacing ?? 8) }; return (x, w) }
    }
    private func rows(_ boxes: [Box], _ columns: [(x: CGFloat, width: CGFloat)]) -> [CGFloat] { stride(from: 0, to: boxes.count, by: columns.count).map { start in zip(boxes[start...], columns).map { $0.fit(Proposal(width: $1.width)).height }.max() ?? 0 } }
    func size(_ boxes: [Box], _ p: Proposal) -> CGSize { let width = p.width.map { $0.isFinite ? $0 : 400 } ?? 400, r = rows(boxes, columns(width)); return CGSize(width: width, height: r.reduce(0, +) + spacing * CGFloat(max(0, r.count - 1))) }
    func place(_ boxes: [Box], in size: CGSize, _ p: Proposal) {
        let c = columns(size.width), r = rows(boxes, c)
        var y: CGFloat = 0
        for (n, height) in r.enumerated() {
            for (i, (box, column)) in zip(boxes[(n * c.count)...], c).enumerated() {
                // An adaptive one says it for all that it makes.
                let q = Proposal(width: column.width), place = (items[min(i, items.count - 1)].alignment ?? .center).place(box.fit(q), in: CGSize(width: column.width, height: height))
                box.place(CGPoint(x: column.x + place.x, y: y + place.y), q)
            }
            y += height + spacing
        }
    }
}
public struct LazyVGrid<Content: View>: View {
    let arrangement: VerticalGrid, content: Content
    public init(columns: [GridItem], alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) { arrangement = VerticalGrid(items: columns, spacing: spacing ?? 8, alignment: alignment); self.content = content() }
    public var body: some View { Arranged(arrangement: arrangement, inside: content) }
}

/// The first of its views that fits.
public struct ViewThatFits<Content: View>: ContainerView {
    let axes: Axis.Set, inside: Content
    public init(in axes: Axis.Set = [.horizontal, .vertical], @ViewBuilder content: () -> Content) { self.axes = axes; inside = content() }
    func makeBox(_ host: HostView) -> FittingBox { FittingBox(host) }
    func update(_ box: FittingBox, _ env: EnvironmentValues) { box.axes = axes }
}
final class FittingBox: Box {
    var axes: Axis.Set = []
    private(set) var shown: Box?
    private func choice(_ p: Proposal) -> Box? {
        children.first { child in
            let s = child.fit(.ideal)
            return (!axes.contains(.horizontal) || p.width == nil || s.width <= p.width! + 0.01) && (!axes.contains(.vertical) || p.height == nil || (axes.contains(.horizontal) ? s : child.fit(Proposal(width: p.width))).height <= p.height! + 0.01)
        } ?? children.last
    }
    override func measure(_ p: Proposal) -> CGSize { choice(p)?.fit(p) ?? .zero }
    override func arrange(_ p: Proposal) { let new = choice(p); if new !== shown { repaint(); shown = new }; new?.place(.zero, p) }
    override func hides(_ child: Box) -> Bool { child !== shown }
    override func paint(in context: CGContext) { shown?.paintPlaced(in: context) }
    override func hit(_ p: CGPoint) -> Box? { shown.flatMap { $0.hit($0.inward(p)) } }
    override func baseline(last: Bool) -> CGFloat? { shown?.baseline(last: last) }
    override func baseline(last: Bool, at p: Proposal) -> CGFloat? { choice(p)?.baseline(last: last, at: p) }
}
