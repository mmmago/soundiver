import Foundation
import Observation

@MainActor @preconcurrency public protocol View {
    associatedtype Body: View
    @ViewBuilder var body: Body { get }
    /// What keeps it on screen. Only those of the kit have another one than the element that reads `body`.
    static func _make(_ view: Self, in context: ElementContext) -> ViewElement<Self>
}
extension View { public static func _make(_ view: Self, in context: ElementContext) -> ViewElement<Self> { CompositeElement(view, context) } }

extension Never: View { public var body: Never { fatalError() } }

/// One with an element of its own.
@MainActor @preconcurrency protocol PrimitiveView: View where Body == Never { func makeElement(_ context: ElementContext) -> ViewElement<Self> }
extension PrimitiveView {
    public var body: Never { fatalError() }
    public static func _make(_ view: Self, in context: ElementContext) -> ViewElement<Self> { view.makeElement(context) }
}

@MainActor public struct ElementContext { let parent: Element?, env: EnvironmentValues, host: HostView }

/// A view on screen. Those that show something have boxes, the others only what makes them.
@MainActor public class Element {
    private(set) weak var parent: Element?
    let host: HostView
    let depth: Int
    var env: EnvironmentValues
    private(set) var isMounted = true
    var isDirty = false
    /// How what changes because of it moves.
    var animation: Animation?

    init(_ context: ElementContext) { parent = context.parent; host = context.host; env = context.env; depth = (context.parent?.depth ?? 0) + 1 }
    /// Those that go in what is above it, in order.
    var boxes: [Box] { [] }
    /// A view under it has other boxes than before.
    func boxesChanged() { if let parent { parent.boxesChanged() } else { host.boxesChanged() } }
    func rebuild() { isDirty = false }
    func unmount() { isMounted = false }
    final func markDirty() {
        guard !isDirty, isMounted else { return }
        isDirty = true
        animation = Transaction.current.animation
        Updates.add(self)
    }
    func context(_ env: EnvironmentValues? = nil) -> ElementContext { ElementContext(parent: self, env: env ?? self.env, host: host) }
}

@MainActor public class ViewElement<V: View>: Element {
    var view: V
    init(_ view: V, _ context: ElementContext) { self.view = view; super.init(context) }
    func update(_ new: V, _ env: EnvironmentValues) { view = new; self.env = env }
}

/// One whose body is read again when something that it read changes.
final class CompositeElement<V: View>: ViewElement<V> {
    private var child: ViewElement<V.Body>!
    private let links = Links(V.self)
    override init(_ view: V, _ context: ElementContext) {
        super.init(view, context)
        links.connect(&self.view, self)
        child = V.Body._make(read(), in: self.context())
    }
    override var boxes: [Box] { child?.boxes ?? [] }
    private func read() -> V.Body { tracked { view.body } }
    override func update(_ new: V, _ env: EnvironmentValues) {
        let isNewEnvironment = !self.env.isSame(as: env)
        self.env = env
        let readsNew = isNewEnvironment && links.environmentChanged(env)
        if !isDirty, !readsNew, Same.of(view, new) { if isNewEnvironment { child.update(child.view, env) }; return }
        view = new
        rebuild()
    }
    override func rebuild() {
        isDirty = false
        links.connect(&view, self)
        child.update(read(), env)
    }
    override func unmount() { super.unmount(); child.unmount(); links.removed() }
}

extension Element {
    /// `read`, which is done again when something it read changes.
    func tracked<T>(_ read: () -> T) -> T {
        withObservationTracking(read) { [weak self] in
            if Thread.isMainThread { MainActor.assumeIsolated { self?.markDirty() } } else { Task { @MainActor in self?.markDirty() } }
        }
    }
}

/// The views to read again, all at once before the next picture.
@MainActor enum Updates {
    private static var dirty: [Element] = []
    private static var actions: [() -> Void] = []
    private static var isFlushing = false

    static func add(_ element: Element) { dirty.append(element); element.host.window?.wake(); if !isFlushing { NSApp.wakeForUpdates() } }
    /// Once the views are up to date.
    static func after(_ action: @escaping () -> Void) { actions.append(action); if !isFlushing { NSApp.wakeForUpdates() } }
    static var isPending: Bool { !dirty.isEmpty || !actions.isEmpty }

    static func flush() {
        guard !isFlushing, isPending else { return }
        isFlushing = true
        defer { isFlushing = false }
        for _ in 0..<60 {
            while !dirty.isEmpty {
                let batch = dirty.sorted { $0.depth < $1.depth }
                dirty = []
                for element in batch where element.isDirty && element.isMounted { Transaction.with(element.animation) { element.rebuild() } }
            }
            guard !actions.isEmpty else { return }
            let batch = actions
            actions = []
            for action in batch { action() }
        }
    }
}

@MainActor public struct Transaction {
    public var animation: Animation?
    public var disablesAnimations = false
    static var current = Transaction()
    static func with<T>(_ animation: Animation?, _ body: () throws -> T) rethrows -> T {
        let former = current
        current.animation = animation
        defer { current = former }
        return try body()
    }
}
@MainActor @discardableResult public func withAnimation<Result>(_ animation: Animation? = .default, _ body: () throws -> Result) rethrows -> Result { try Transaction.with(animation, body) }

// MARK: Structure

@resultBuilder public struct ViewBuilder {
    public static func buildExpression<Content: View>(_ content: Content) -> Content { content }
    public static func buildBlock() -> EmptyView { EmptyView() }
    public static func buildBlock<Content: View>(_ content: Content) -> Content { content }
    public static func buildBlock<each Content: View>(_ content: repeat each Content) -> TupleView<repeat each Content> { TupleView(content: (repeat each content)) }
    public static func buildIf<Content: View>(_ content: Content?) -> Content? { content }
    public static func buildEither<A: View, B: View>(first: A) -> _ConditionalContent<A, B> { .first(first) }
    public static func buildEither<A: View, B: View>(second: B) -> _ConditionalContent<A, B> { .second(second) }
    public static func buildLimitedAvailability<Content: View>(_ content: Content) -> AnyView { AnyView(content) }
}

public struct EmptyView: PrimitiveView, Sendable {
    public nonisolated init() {}
    func makeElement(_ context: ElementContext) -> ViewElement<EmptyView> { ViewElement(self, context) }
}

public struct TupleView<each Content: View>: PrimitiveView {
    nonisolated(unsafe) let content: (repeat each Content)
    nonisolated init(content: (repeat each Content)) { self.content = content }
    func makeElement(_ context: ElementContext) -> ViewElement<Self> { TupleElement<repeat each Content>(self, context) }
}
final class TupleElement<each Content: View>: ViewElement<TupleView<repeat each Content>> {
    private var children: [Element] = []
    override init(_ view: TupleView<repeat each Content>, _ context: ElementContext) {
        super.init(view, context)
        // In a split view, each has a host of its own.
        let maker = PaneMaker.next
        PaneMaker.next = nil
        func add<V: View>(_ view: V) {
            guard let maker else { children.append(V._make(view, in: self.context())); return }
            let host = PaneView(frame: .zero), element = V._make(view, in: ElementContext(parent: self, env: self.env, host: host))
            maker.panes.append((host, element))
            children.append(element)
        }
        repeat add(each view.content)
    }
    override var boxes: [Box] { children.count == 1 ? children[0].boxes : children.flatMap(\.boxes) }
    override func update(_ new: TupleView<repeat each Content>, _ env: EnvironmentValues) {
        super.update(new, env)
        var i = 0
        func next<V: View>(_ view: V) { (children[i] as! ViewElement<V>).update(view, env); i += 1 }
        repeat next(each new.content)
    }
    override func unmount() { super.unmount(); children.forEach { $0.unmount() } }
}

public enum _ConditionalContent<A: View, B: View>: PrimitiveView {
    case first(A), second(B)
    func makeElement(_ context: ElementContext) -> ViewElement<Self> { ConditionalElement(self, context) }
}
final class ConditionalElement<A: View, B: View>: ViewElement<_ConditionalContent<A, B>> {
    private var a: ViewElement<A>?, b: ViewElement<B>?
    override init(_ view: _ConditionalContent<A, B>, _ context: ElementContext) { super.init(view, context); make() }
    private func make() { switch view { case .first(let view): a = A._make(view, in: context()); case .second(let view): b = B._make(view, in: context()) } }
    override var boxes: [Box] { a?.boxes ?? b?.boxes ?? [] }
    override func update(_ new: _ConditionalContent<A, B>, _ env: EnvironmentValues) {
        super.update(new, env)
        switch new {
        case .first(let view) where a != nil: a!.update(view, env)
        case .second(let view) where b != nil: b!.update(view, env)
        default:
            a?.unmount(); b?.unmount(); a = nil; b = nil
            make()
            boxesChanged()
        }
    }
    override func unmount() { super.unmount(); a?.unmount(); b?.unmount() }
}

extension Optional: View where Wrapped: View {
    public var body: Never { fatalError() }
    public static func _make(_ view: Self, in context: ElementContext) -> ViewElement<Self> { OptionalElement(view, context) }
}
final class OptionalElement<Wrapped: View>: ViewElement<Wrapped?> {
    private var child: ViewElement<Wrapped>?
    override init(_ view: Wrapped?, _ context: ElementContext) { super.init(view, context); child = view.map { Wrapped._make($0, in: self.context()) } }
    override var boxes: [Box] { child?.boxes ?? [] }
    override func update(_ new: Wrapped?, _ env: EnvironmentValues) {
        super.update(new, env)
        if let new, let child { child.update(new, env) } else if child != nil || new != nil {
            child?.unmount()
            child = new.map { Wrapped._make($0, in: context()) }
            boxesChanged()
        }
    }
    override func unmount() { super.unmount(); child?.unmount() }
}

/// A view of any type, which knows how to make its element and to compare itself.
@MainActor class AnyViewBox {
    func make(_ context: ElementContext) -> Element { fatalError() }
    /// False when it's of another type.
    func update(_ element: Element, _ env: EnvironmentValues) -> Bool { false }
    nonisolated func isSame(as other: AnyViewBox) -> Bool { self === other }
}
final class TypedViewBox<V: View>: AnyViewBox {
    nonisolated(unsafe) let view: V
    nonisolated init(_ view: V) { self.view = view }
    override func make(_ context: ElementContext) -> Element { V._make(view, in: context) }
    override func update(_ element: Element, _ env: EnvironmentValues) -> Bool { guard let element = element as? ViewElement<V> else { return false }; element.update(view, env); return true }
    override nonisolated func isSame(as other: AnyViewBox) -> Bool { (other as? TypedViewBox<V>).map { Same.of(view, $0.view) } ?? false }
}
public struct AnyView: PrimitiveView, Comparing {
    let box: AnyViewBox
    public nonisolated init<V: View>(_ view: V) { box = (view as? AnyView)?.box ?? TypedViewBox(view) }
    public nonisolated init<V: View>(erasing view: V) { self.init(view) }
    nonisolated func isSame(as other: AnyView) -> Bool { box.isSame(as: other.box) }
    func makeElement(_ context: ElementContext) -> ViewElement<AnyView> { AnyElement(self, context) }
}
final class AnyElement: ViewElement<AnyView> {
    private var child: Element!
    override init(_ view: AnyView, _ context: ElementContext) { super.init(view, context); child = view.box.make(self.context()) }
    override var boxes: [Box] { child?.boxes ?? [] }
    override func update(_ new: AnyView, _ env: EnvironmentValues) {
        super.update(new, env)
        if !new.box.update(child, env) { child.unmount(); child = new.box.make(context()); boxesChanged() }
    }
    override func unmount() { super.unmount(); child.unmount() }
}

public struct Group<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: Content { content }
}

/// `id(_:)`: another identity makes another view, as at first.
struct IdentifiedView<Content: View, ID: Hashable>: PrimitiveView {
    let content: Content, id: ID
    func makeElement(_ context: ElementContext) -> ViewElement<Self> { IdentifiedElement(self, context) }
}
final class IdentifiedElement<Content: View, ID: Hashable>: ViewElement<IdentifiedView<Content, ID>> {
    private var child: ViewElement<Content>!
    override init(_ view: IdentifiedView<Content, ID>, _ context: ElementContext) { super.init(view, context); make() }
    private func make() { child = Content._make(view.content, in: context()); for box in child.boxes { box.identity = AnyHashable(view.id) } }
    override var boxes: [Box] { child?.boxes ?? [] }
    override func update(_ new: IdentifiedView<Content, ID>, _ env: EnvironmentValues) {
        let isSame = view.id == new.id
        super.update(new, env)
        if isSame { child.update(new.content, env) } else { child.unmount(); make(); boxesChanged() }
    }
    override func unmount() { super.unmount(); child.unmount() }
}

public struct ForEach<Data: RandomAccessCollection, ID: Hashable, Content>: Comparing {
    let data: Data, id: (Data.Element) -> ID, content: (Data.Element) -> Content
    var move: ((IndexSet, Int) -> Void)?, delete: ((IndexSet) -> Void)?
    public var dynamicViewContent: Data { data }
    func isSame(as other: Self) -> Bool { false }
}
extension ForEach: View, PrimitiveView where Content: View {
    public init(_ data: Data, @ViewBuilder content: @escaping (Data.Element) -> Content) where Data.Element: Identifiable, ID == Data.Element.ID { self.data = data; id = { $0.id }; self.content = content }
    public init(_ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder content: @escaping (Data.Element) -> Content) { self.data = data; self.id = { $0[keyPath: id] }; self.content = content }
    public func onMove(perform action: ((IndexSet, Int) -> Void)?) -> Self { var copy = self; copy.move = action; return copy }
    public func onDelete(perform action: ((IndexSet) -> Void)?) -> Self { var copy = self; copy.delete = action; return copy }
    func makeElement(_ context: ElementContext) -> ViewElement<Self> { ForEachElement(self, context) }
}
extension ForEach where Data == Range<Int>, ID == Int, Content: View {
    public init(_ data: Range<Int>, @ViewBuilder content: @escaping (Int) -> Content) { self.data = data; id = { $0 }; self.content = content }
}
extension ForEach {
    public init<C: RandomAccessCollection & MutableCollection>(_ data: Binding<C>, @ViewBuilder content: @escaping (Binding<C.Element>) -> Content) where Data == [Binding<C.Element>], C.Element: Identifiable, ID == C.Element.ID, C.Index: Hashable, Content: View {
        self.data = data.wrappedValue.indices.map { index in Binding(get: { data.wrappedValue[index] }, set: { data.wrappedValue[index] = $0 }) }
        id = { $0.wrappedValue.id }
        self.content = content
    }
}
final class ForEachElement<Data: RandomAccessCollection, ID: Hashable, Content: View>: ViewElement<ForEach<Data, ID, Content>> {
    private var children: [(id: ID, element: ViewElement<Content>)] = []
    override init(_ view: ForEach<Data, ID, Content>, _ context: ElementContext) { super.init(view, context); build(isFirst: true) }
    override var boxes: [Box] { children.flatMap(\.element.boxes) }
    private var isBuilding = false
    override func boxesChanged() { if isBuilding { needsNotice = true } else { number(); super.boxesChanged() } }
    override func rebuild() { isDirty = false; build() }
    /// The content reads the models: what changes there makes it again.
    private func build(isFirst: Bool = false) {
        let new = tracked { view.data.map { (view.id($0), view.content($0)) } }
        let former = children.map(\.id)
        isBuilding = true
        var known: [ID: ViewElement<Content>] = [:]
        for child in children { known[child.id] = child.element }
        children = new.map { id, content in
            if let element = known.removeValue(forKey: id) { element.update(content, env); return (id, element) }
            return (id, Content._make(content, in: context()))
        }
        for element in known.values { element.unmount() }
        isBuilding = false
        number()
        // The first ones are read by what it's being made for.
        if !isFirst, former != children.map(\.id) || needsNotice { super.boxesChanged() }
        needsNotice = false
    }
    private var needsNotice = false
    private func number() {
        for (index, child) in children.enumerated() { for box in child.element.boxes { box.identity = box.identity ?? AnyHashable(child.id); box.moved = view.move.map { ForEachPlace(index: index, count: children.count, move: $0) } } }
    }
    override func update(_ new: ForEach<Data, ID, Content>, _ env: EnvironmentValues) { super.update(new, env); build() }
    override func unmount() { super.unmount(); children.forEach { $0.element.unmount() } }
}
/// Where a row is in the `ForEach` whose rows can be dragged.
struct ForEachPlace { let index, count: Int, move: (IndexSet, Int) -> Void }

extension RangeReplaceableCollection where Self: MutableCollection & RandomAccessCollection, Index == Int {
    /// As a list asks once its rows were dragged: `to` counts those that move.
    public mutating func move(fromOffsets source: IndexSet, toOffset to: Int) {
        let moved = source.map { self[startIndex + $0] }, before = source.count { $0 < to }
        for index in source.reversed() { remove(at: startIndex + index) }
        insert(contentsOf: moved, at: startIndex + to - before)
    }
    public mutating func remove(atOffsets offsets: IndexSet) { for index in offsets.reversed() { remove(at: startIndex + index) } }
}
