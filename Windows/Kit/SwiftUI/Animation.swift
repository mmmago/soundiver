import Foundation
import SDPlatform

public struct Animation: Equatable, Sendable {
    enum Curve: Equatable, Sendable { case bezier(Double, Double, Double, Double), spring(bounce: Double) }
    let curve: Curve, duration: Double
    var wait = 0.0, repeats = false, reverses = false
    init(_ curve: Curve, _ duration: Double) { self.curve = curve; self.duration = duration }
    public static let `default` = smooth, linear = linear(duration: 0.35), easeIn = easeIn(duration: 0.35), easeOut = easeOut(duration: 0.35), easeInOut = easeInOut(duration: 0.35), smooth = smooth(duration: 0.5), snappy = snappy(duration: 0.5), bouncy = bouncy(duration: 0.5)
    public static func linear(duration: Double) -> Animation { .init(.bezier(0, 0, 1, 1), duration) }
    public static func easeIn(duration: Double) -> Animation { .init(.bezier(0.42, 0, 1, 1), duration) }
    public static func easeOut(duration: Double) -> Animation { .init(.bezier(0, 0, 0.58, 1), duration) }
    public static func easeInOut(duration: Double) -> Animation { .init(.bezier(0.42, 0, 0.58, 1), duration) }
    public static func smooth(duration: Double = 0.5, extraBounce: Double = 0) -> Animation { .init(.spring(bounce: extraBounce), duration) }
    public static func snappy(duration: Double = 0.5, extraBounce: Double = 0) -> Animation { .init(.spring(bounce: 0.15 + extraBounce), duration) }
    public static func bouncy(duration: Double = 0.5, extraBounce: Double = 0) -> Animation { .init(.spring(bounce: 0.3 + extraBounce), duration) }
    public static func spring(duration: Double = 0.5, bounce: Double = 0) -> Animation { .init(.spring(bounce: bounce), duration) }
    public func delay(_ seconds: Double) -> Animation { var new = self; new.wait = seconds; return new }
    public func repeatForever(autoreverses: Bool = true) -> Animation { var new = self; new.repeats = true; new.reverses = autoreverses; return new }

    /// How far along it is, `time` seconds after it began; nil once it's over.
    func place(at time: Double) -> Double? {
        var t = time - wait
        guard t > 0 else { return 0 }
        if repeats {
            let turn = Int(t / duration)
            t = t.truncatingRemainder(dividingBy: duration)
            if reverses, turn % 2 == 1 { t = duration - t }
        }
        switch curve {
        case .bezier(let a, let b, let c, let d): return t >= duration ? nil : UnitCurve((a, b, c, d)).value(at: t / duration)
        case .spring(let bounce):
            guard t < duration * 2.2 else { return nil }
            let w = 2 * Double.pi / duration, z = max(0.05, 1 - bounce)
            if z >= 1 { return 1 - exp(-w * t) * (1 + w * t) }
            let damped = w * (1 - z * z).squareRoot()
            return 1 - exp(-z * w * t) * (cos(damped * t) + z * w / damped * sin(damped * t))
        }
    }
}

/// A number that goes to where it's set over a while.
struct Moving {
    private(set) var target: CGFloat
    private var from: CGFloat = 0, start = 0.0, animation: Animation?
    init(_ value: CGFloat) { target = value }
    var isMoving: Bool { animation != nil }
    @MainActor mutating func set(_ value: CGFloat) {
        guard value != target else { return }
        let now = self.now
        target = value
        if let new = Transaction.current.animation, now.isFinite, value.isFinite { from = now; start = sd_time(); animation = new } else { animation = nil }
    }
    var now: CGFloat {
        guard let animation, let part = animation.place(at: sd_time() - start) else { return target }
        return from + (target - from) * CGFloat(part)
    }
    /// Whether it still moves.
    mutating func tick() -> Bool { if let a = animation, a.place(at: sd_time() - start) == nil { animation = nil }; return animation != nil }
}

/// One whose place or look moves by itself for a while.
@MainActor protocol Animating: Box { /// Whether it goes on moving.
    func tick() -> Bool }

struct AnimationWhen<Content: View, Value: Equatable>: PrimitiveView {
    let content: Content, animation: Animation?, value: Value
    func makeElement(_ context: ElementContext) -> ViewElement<Self> { AnimationElement(self, context) }
}
/// What changes in it along with the value moves.
final class AnimationElement<Content: View, Value: Equatable>: ViewElement<AnimationWhen<Content, Value>> {
    private var child: ViewElement<Content>!
    override init(_ view: AnimationWhen<Content, Value>, _ context: ElementContext) { super.init(view, context); child = Content._make(view.content, in: self.context()) }
    override var boxes: [Box] { child?.boxes ?? [] }
    override func update(_ new: AnimationWhen<Content, Value>, _ env: EnvironmentValues) {
        let animation = new.value != view.value ? new.animation : Transaction.current.animation
        super.update(new, env)
        Transaction.with(animation) { child.update(new.content, env) }
    }
    override func unmount() { super.unmount(); child.unmount() }
}
/// `animation(_:) { $0.opacity(…) }`: only what is changed there moves.
struct AnimatedPart<Content: View, Changed: View>: PrimitiveView {
    let content: Content, animation: Animation?, change: (AnyView) -> Changed
    func makeElement(_ context: ElementContext) -> ViewElement<Self> { AnimatedPartElement(self, context) }
}
final class AnimatedPartElement<Content: View, Changed: View>: ViewElement<AnimatedPart<Content, Changed>> {
    private var child: ViewElement<Changed>!
    override init(_ view: AnimatedPart<Content, Changed>, _ context: ElementContext) { super.init(view, context); child = Changed._make(view.change(AnyView(view.content)), in: self.context()) }
    override var boxes: [Box] { child?.boxes ?? [] }
    override func update(_ new: AnimatedPart<Content, Changed>, _ env: EnvironmentValues) { super.update(new, env); Transaction.with(new.animation) { child.update(new.change(AnyView(new.content)), env) } }
    override func unmount() { super.unmount(); child.unmount() }
}
extension View {
    public func animation<V: Equatable>(_ animation: Animation?, value: V) -> some View { AnimationWhen(content: self, animation: animation, value: value) }
    public func animation<V: View>(_ animation: Animation?, @ViewBuilder body: @escaping (AnyView) -> V) -> some View { AnimatedPart(content: self, animation: animation, change: body) }
}

// MARK: TimelineView

public struct AnimationTimelineSchedule: Sendable { let interval: Double, isPaused: Bool
    public init(minimumInterval: Double? = nil, paused: Bool = false) { interval = minimumInterval ?? 0; isPaused = paused }
}
extension AnimationTimelineSchedule {
    public static var animation: Self { .init() }
    public static func animation(minimumInterval: Double? = nil, paused: Bool = false) -> Self { .init(minimumInterval: minimumInterval, paused: paused) }
}
/// Not in the view itself: its content couldn't be worked out from it.
public struct TimelineViewDefaultContext: Sendable { public let date: Date }
public struct TimelineView<Content: View>: PrimitiveView {
    public typealias Context = TimelineViewDefaultContext
    let schedule: AnimationTimelineSchedule, content: (Context) -> Content
    public init(_ schedule: AnimationTimelineSchedule, @ViewBuilder content: @escaping (Context) -> Content) { self.schedule = schedule; self.content = content }
    func makeElement(_ context: ElementContext) -> ViewElement<Self> { TimelineElement(self, context) }
}
final class TimelineElement<Content: View>: ViewElement<TimelineView<Content>> {
    private var child: ViewElement<Content>!
    private var last = 0.0
    override init(_ view: TimelineView<Content>, _ context: ElementContext) { super.init(view, context); child = Content._make(read(), in: self.context()); host.everyFrame[ObjectIdentifier(self)] = { [weak self] in self?.frame() ?? false } }
    private func read() -> Content { last = sd_time(); return tracked { view.content(.init(date: .now)) } }
    override var boxes: [Box] { child?.boxes ?? [] }
    private func frame() -> Bool {
        guard isMounted else { return false }
        if !view.schedule.isPaused, sd_time() - last >= view.schedule.interval - 0.004 { rebuild() }
        return !view.schedule.isPaused
    }
    override func rebuild() { isDirty = false; child.update(read(), env) }
    override func update(_ new: TimelineView<Content>, _ env: EnvironmentValues) { super.update(new, env); rebuild() }
    override func unmount() { super.unmount(); child.unmount(); host.everyFrame[ObjectIdentifier(self)] = nil }
}
