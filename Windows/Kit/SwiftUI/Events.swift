import Foundation

// What is done as views come, change and go; modifiers written by the app.

@MainActor @preconcurrency public protocol ViewModifier {
    associatedtype Body: View
    typealias Content = AnyView
    @ViewBuilder func body(content: Content) -> Body
}
public struct ModifiedContent<Base: View, Modifier: ViewModifier>: View {
    let base: Base, modifier: Held<Modifier>
    public var body: some View { modifier.value.body(content: AnyView(base)) }
}
extension View {
    public func modifier<M: ViewModifier>(_ modifier: M) -> ModifiedContent<Self, M> { ModifiedContent(base: self, modifier: Held(modifier)) }
}

/// Does something with its element, and shows its content as it is.
@MainActor protocol Observing { associatedtype Memory; func start(_ element: Element) -> Memory; func changed(from old: Self, _ memory: inout Memory, _ element: Element); func ended(_ memory: Memory) }
struct Observed<Content: View, O: Observing>: PrimitiveView {
    let content: Content, observer: O
    func makeElement(_ context: ElementContext) -> ViewElement<Self> { ObservedElement(self, context) }
}
final class ObservedElement<Content: View, O: Observing>: ViewElement<Observed<Content, O>> {
    private var child: ViewElement<Content>!, memory: O.Memory!
    override init(_ view: Observed<Content, O>, _ context: ElementContext) {
        super.init(view, context)
        child = Content._make(view.content, in: self.context())
        memory = view.observer.start(self)
    }
    override var boxes: [Box] { child?.boxes ?? [] }
    override func update(_ new: Observed<Content, O>, _ env: EnvironmentValues) {
        let old = view.observer
        super.update(new, env)
        child.update(new.content, env)
        new.observer.changed(from: old, &memory, self)
    }
    override func unmount() { super.unmount(); view.observer.ended(memory); child.unmount() }
}
extension View { func observed<O: Observing>(_ observer: O) -> Observed<Self, O> { Observed(content: self, observer: observer) } }

struct Appearing: Observing {
    let appears: (() -> Void)?, leaves: (() -> Void)?
    func start(_ element: Element) { if let appears { Updates.after(appears) } }
    func changed(from old: Self, _ memory: inout Void, _ element: Element) {}
    func ended(_ memory: Void) { if let leaves { Updates.after(leaves) } }
}
struct Changing<V: Equatable>: Observing {
    let value: V, initial: Bool, action: (V, V) -> Void
    func start(_ element: Element) { if initial { let action = action, value = value; Updates.after { action(value, value) } } }
    func changed(from old: Self, _ memory: inout Void, _ element: Element) { if old.value != value { let action = action, value = value, former = old.value; Updates.after { action(former, value) } } }
    func ended(_ memory: Void) {}
}
struct Tasking<ID: Equatable>: Observing {
    let id: ID, action: @Sendable () async -> Void
    func start(_ element: Element) -> Task<Void, Never> { let action = action; return Task { @MainActor in await action() } }
    func changed(from old: Self, _ memory: inout Task<Void, Never>, _ element: Element) { if old.id != id { memory.cancel(); memory = start(element) } }
    func ended(_ memory: Task<Void, Never>) { memory.cancel() }
}
/// What `NotificationCenter.publisher(for:)` gives: no Combine here.
public struct NotificationPublisher { let center: NotificationCenter, name: Notification.Name, object: AnyObject? }
extension NotificationCenter { public func publisher(for name: Notification.Name, object: AnyObject? = nil) -> NotificationPublisher { NotificationPublisher(center: self, name: name, object: object) } }
struct Receiving: Observing {
    let publisher: NotificationPublisher, action: (Notification) -> Void
    final class Memory { var action: (Notification) -> Void; var token: (any NSObjectProtocol)?; init(_ action: @escaping (Notification) -> Void) { self.action = action } }
    func start(_ element: Element) -> Memory {
        let memory = Memory(action)
        nonisolated(unsafe) let held = memory
        memory.token = publisher.center.addObserver(forName: publisher.name, object: publisher.object, queue: nil) { note in
            nonisolated(unsafe) let note = note
            if Thread.isMainThread { held.action(note) } else { DispatchQueue.main.async { held.action(note) } }
        }
        return memory
    }
    func changed(from old: Self, _ memory: inout Memory, _ element: Element) { memory.action = action }
    func ended(_ memory: Memory) { memory.token.map(publisher.center.removeObserver) }
}
extension View {
    public func onAppear(perform action: (() -> Void)? = nil) -> some View { observed(Appearing(appears: action, leaves: nil)) }
    public func onDisappear(perform action: (() -> Void)? = nil) -> some View { observed(Appearing(appears: nil, leaves: action)) }
    public func onChange<V: Equatable>(of value: V, initial: Bool = false, _ action: @escaping (V, V) -> Void) -> some View { observed(Changing(value: value, initial: initial, action: action)) }
    public func onChange<V: Equatable>(of value: V, initial: Bool = false, _ action: @escaping () -> Void) -> some View { observed(Changing(value: value, initial: initial) { _, _ in action() }) }
    public func task(priority: TaskPriority = .userInitiated, _ action: @escaping @MainActor @Sendable () async -> Void) -> some View { observed(Tasking(id: 0, action: action)) }
    public func task<ID: Equatable>(id: ID, priority: TaskPriority = .userInitiated, _ action: @escaping @MainActor @Sendable () async -> Void) -> some View { observed(Tasking(id: id, action: action)) }
    public func onReceive(_ publisher: NotificationPublisher, perform action: @escaping (Notification) -> Void) -> some View { observed(Receiving(publisher: publisher, action: action)) }
}

// Nothing is told to assistive apps yet.
extension View {
    public func accessibilityLabel(_ text: LocalizedStringKey) -> some View { self }
    @_disfavoredOverload public func accessibilityLabel<S: StringProtocol>(_ text: S) -> some View { self }
    public func accessibilityLabel(_ text: Text) -> some View { self }
    public func accessibilityValue(_ text: LocalizedStringKey) -> some View { self }
    @_disfavoredOverload public func accessibilityValue<S: StringProtocol>(_ text: S) -> some View { self }
    public func accessibilityValue(_ text: Text) -> some View { self }
    public func accessibilityHint(_ text: LocalizedStringKey) -> some View { self }
    public func accessibilityHidden(_ isHidden: Bool) -> some View { self }
    public func accessibilityElement(children: AccessibilityChildBehavior = .ignore) -> some View { self }
    public func accessibilityAddTraits(_ traits: AccessibilityTraits) -> some View { self }
    public func accessibilityRemoveTraits(_ traits: AccessibilityTraits) -> some View { self }
    public func accessibilityAdjustableAction(_ action: @escaping (AccessibilityAdjustmentDirection) -> Void) -> some View { self }
    public func accessibilityAction(_ action: @escaping () -> Void) -> some View { self }
    public func accessibilityAction(named name: LocalizedStringKey, _ action: @escaping () -> Void) -> some View { self }
    public func accessibilityAction(named name: Text, _ action: @escaping () -> Void) -> some View { self }
    public func accessibilityActions<Content: View>(@ViewBuilder _ content: () -> Content) -> some View { self }
    public func accessibilityIdentifier(_ identifier: String) -> some View { self }
}
public enum AccessibilityAdjustmentDirection: Sendable { case increment, decrement }
public struct AccessibilityChildBehavior: Sendable { public static let ignore = Self(), contain = Self(), combine = Self() }
public struct AccessibilityTraits: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
    public static let isButton = Self(rawValue: 1), isSelected = Self(rawValue: 2), isHeader = Self(rawValue: 4), isImage = Self(rawValue: 8), isStaticText = Self(rawValue: 16), updatesFrequently = Self(rawValue: 32), isToggle = Self(rawValue: 64)
}
