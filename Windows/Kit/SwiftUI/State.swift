import Foundation
import Observation

public protocol DynamicProperty {}

/// One whose value is kept by the element of the view it's in, or comes from there.
protocol LinkedProperty: DynamicProperty {
    /// `place` is that of the property in the view, `storage` what this returned the last time.
    @MainActor static func link(_ place: UnsafeMutableRawPointer, storage: AnyObject?, element: Element) -> AnyObject
}

/// The properties of a view, or of something like it, that are linked to its element.
@MainActor final class Links {
    private static var plans: [ObjectIdentifier: [(offset: Int, type: any LinkedProperty.Type)]] = [:]
    private let plan: [(offset: Int, type: any LinkedProperty.Type)]
    private var storages: [AnyObject?]

    init(_ type: Any.Type) {
        let id = ObjectIdentifier(type)
        plan = Self.plans[id] ?? Self.properties(of: type)
        Self.plans[id] = plan
        storages = Array(repeating: nil, count: plan.count)
    }
    private static func properties(of type: Any.Type) -> [(offset: Int, type: any LinkedProperty.Type)] {
        Same.fields(type).flatMap { field -> [(offset: Int, type: any LinkedProperty.Type)] in
            if let linked = field.type as? any LinkedProperty.Type { return [(field.offset, linked)] }
            if let holder = field.type as? any PropertyHolder.Type { return properties(of: holder.held).map { (field.offset + $0.offset, $0.type) } }
            return []
        }
    }
    func connect<T>(_ value: inout T, _ element: Element) {
        guard !plan.isEmpty else { return }
        withUnsafeMutablePointer(to: &value) { place in
            for (i, field) in plan.enumerated() { storages[i] = field.type.link(UnsafeMutableRawPointer(place) + field.offset, storage: storages[i], element: element) }
        }
    }
    /// Reads the environment again. Whether something that was read there changed.
    func environmentChanged(_ env: EnvironmentValues) -> Bool {
        var changed = false
        for storage in storages { if let storage = storage as? any EnvironmentReading, storage.read(env) { changed = true } }
        return changed
    }
    func removed() { for storage in storages { (storage as? any Removable)?.removed() } }
}
/// A style or a modifier kept in a view, whose properties are linked as those of the view.
protocol PropertyHolder { static var held: Any.Type { get } }
struct Held<Value>: PropertyHolder { var value: Value; init(_ value: Value) { self.value = value }; static var held: Any.Type { Value.self } }
@MainActor protocol Removable { func removed() }
@MainActor protocol EnvironmentReading: AnyObject { func read(_ env: EnvironmentValues) -> Bool }

/// Tells the bodies that read something when it changes, through Observation as the models of the app do.
struct Signal {
    final class Mark: Observable, @unchecked Sendable { var mark: Int { 0 } }
    nonisolated(unsafe) private static let path: KeyPath<Mark, Int> = \Mark.mark
    private let registrar = ObservationRegistrar(), mark = Mark()
    func read() { registrar.access(mark, keyPath: Self.path) }
    func changing(_ change: () -> Void) { registrar.withMutation(of: mark, keyPath: Self.path, change) }
}

final class StateStorage<Value>: @unchecked Sendable {
    private var stored: Value
    private let signal = Signal()
    init(_ value: Value) { stored = value }
    var value: Value {
        get { signal.read(); return stored }
        set { if !Same.of(stored, newValue) { signal.changing { stored = newValue } } }
    }
    var quietly: Value { stored }
}

@propertyWrapper public struct State<Value>: LinkedProperty {
    private let initial: Value
    private var storage: StateStorage<Value>?
    public init(wrappedValue: Value) { initial = wrappedValue }
    public init(initialValue: Value) { initial = initialValue }
    public var wrappedValue: Value { get { storage?.value ?? initial } nonmutating set { storage?.value = newValue } }
    public var projectedValue: Binding<Value> {
        guard let storage else { let initial = initial; return Binding { initial } set: { _ in } }
        return Binding(get: { storage.value }, set: { storage.value = $0 }, place: BindingPlace(root: ObjectIdentifier(storage)))
    }
    static func link(_ place: UnsafeMutableRawPointer, storage: AnyObject?, element: Element) -> AnyObject {
        let state = place.assumingMemoryBound(to: Self.self), storage = storage as? StateStorage<Value> ?? StateStorage(state.pointee.initial)
        state.pointee.storage = storage
        return storage
    }
}
extension State where Value: ExpressibleByNilLiteral { public init() { self.init(wrappedValue: nil) } }
extension State: @unchecked Sendable {}

struct BindingPlace: Equatable { let root: ObjectIdentifier; var path: [AnyKeyPath] = [] }

@propertyWrapper @dynamicMemberLookup public struct Binding<Value>: DynamicProperty, Comparing, @unchecked Sendable {
    private let get: () -> Value, set: (Value) -> Void
    let place: BindingPlace?
    /// What `animation(_:)` gave it.
    init(get: @escaping () -> Value, set: @escaping (Value) -> Void, place: BindingPlace?) { self.get = get; self.set = set; self.place = place }
    public init(get: @escaping () -> Value, set: @escaping (Value) -> Void) { self.init(get: get, set: set, place: nil) }
    public init(projectedValue: Binding<Value>) { self = projectedValue }
    public static func constant(_ value: Value) -> Binding { Binding { value } set: { _ in } }
    public var wrappedValue: Value { get { get() } nonmutating set { set(newValue) } }
    public var projectedValue: Binding<Value> { self }
    public subscript<Member>(dynamicMember path: WritableKeyPath<Value, Member>) -> Binding<Member> {
        Binding<Member>(get: { get()[keyPath: path] }, set: { var value = get(); value[keyPath: path] = $0; set(value) }, place: place.map { BindingPlace(root: $0.root, path: $0.path + [path]) })
    }
    public init<V>(_ base: Binding<V>) where Value == V? { self.init(get: { base.wrappedValue }, set: { if let new = $0 { base.wrappedValue = new } }, place: nil) }
    public init?(_ base: Binding<Value?>) {
        guard let first = base.wrappedValue else { return nil }
        self.init(get: { base.wrappedValue ?? first }, set: { base.wrappedValue = $0 }, place: base.place)
    }
    @MainActor public func animation(_ animation: Animation? = .default) -> Binding<Value> { Binding(get: get, set: { value in withAnimation(animation) { set(value) } }, place: place) }
    func isSame(as other: Binding<Value>) -> Bool { place != nil && place == other.place }
}
extension Binding: Identifiable where Value: Identifiable { public var id: Value.ID { wrappedValue.id } }

@propertyWrapper @dynamicMemberLookup public struct Bindable<Value: AnyObject & Observable>: @unchecked Sendable {
    public var wrappedValue: Value
    public init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
    public init(_ value: Value) { wrappedValue = value }
    public var projectedValue: Bindable<Value> { self }
    public subscript<Member>(dynamicMember path: ReferenceWritableKeyPath<Value, Member>) -> Binding<Member> {
        let object = wrappedValue
        return Binding(get: { object[keyPath: path] }, set: { object[keyPath: path] = $0 }, place: BindingPlace(root: ObjectIdentifier(object), path: [path]))
    }
}

@propertyWrapper public struct AppStorage<Value>: LinkedProperty {
    private let key: String, initial: Value, read: (Any?) -> Value?, write: (Value) -> Any?
    private var storage: StateStorage<Value>?
    private init(_ key: String, _ initial: Value, _ read: @escaping (Any?) -> Value?, _ write: @escaping (Value) -> Any?) { self.key = key; self.initial = initial; self.read = read; self.write = write }
    public init(wrappedValue: Value, _ key: String) where Value == Bool { self.init(key, wrappedValue, { ($0 as? NSNumber)?.boolValue ?? $0 as? Bool }, { $0 }) }
    public init(wrappedValue: Value, _ key: String) where Value == Double { self.init(key, wrappedValue, { ($0 as? NSNumber)?.doubleValue ?? $0 as? Double }, { $0 }) }
    public init(wrappedValue: Value, _ key: String) where Value == String { self.init(key, wrappedValue, { $0 as? String }, { $0 }) }
    public init(wrappedValue: Value, _ key: String) where Value: RawRepresentable, Value.RawValue == String { self.init(key, wrappedValue, { ($0 as? String).flatMap(Value.init(rawValue:)) }, { $0.rawValue }) }
    public var wrappedValue: Value { get { storage?.value ?? initial } nonmutating set { storage?.value = newValue; UserDefaults.standard.set(write(newValue), forKey: key) } }
    public var projectedValue: Binding<Value> { Binding { wrappedValue } set: { wrappedValue = $0 } }
    static func link(_ place: UnsafeMutableRawPointer, storage: AnyObject?, element: Element) -> AnyObject {
        let p = place.assumingMemoryBound(to: Self.self), own = p.pointee
        let storage = storage as? StateStorage<Value> ?? StateStorage(own.read(UserDefaults.standard.object(forKey: own.key)) ?? own.initial)
        p.pointee.storage = storage
        return storage
    }
}

/// The value of a gesture while it goes on.
@propertyWrapper public struct GestureState<Value>: LinkedProperty {
    let initial: Value
    var storage: StateStorage<Value>?
    public init(wrappedValue: Value) { initial = wrappedValue }
    public init(initialValue: Value) { initial = initialValue }
    public var wrappedValue: Value { storage?.value ?? initial }
    public var projectedValue: GestureState<Value> { self }
    static func link(_ place: UnsafeMutableRawPointer, storage: AnyObject?, element: Element) -> AnyObject {
        let p = place.assumingMemoryBound(to: Self.self), storage = storage as? StateStorage<Value> ?? StateStorage(p.pointee.initial)
        p.pointee.storage = storage
        return storage
    }
}

@propertyWrapper public struct FocusState<Value: Hashable>: LinkedProperty {
    private let initial: Value
    private var storage: StateStorage<Value>?
    public init() where Value == Bool { initial = false }
    public init<T: Hashable>() where Value == T? { initial = nil }
    public var wrappedValue: Value { get { storage?.value ?? initial } nonmutating set { storage?.value = newValue } }
    public var projectedValue: Self.Binding { Self.Binding(storage: storage, initial: initial) }
    @propertyWrapper public struct Binding: Comparing {
        let storage: StateStorage<Value>?, initial: Value
        public var wrappedValue: Value { get { storage?.value ?? initial } nonmutating set { storage?.value = newValue } }
        public var projectedValue: Self { self }
        func isSame(as other: Self) -> Bool { storage != nil && storage === other.storage }
    }
    static func link(_ place: UnsafeMutableRawPointer, storage: AnyObject?, element: Element) -> AnyObject {
        let p = place.assumingMemoryBound(to: Self.self), storage = storage as? StateStorage<Value> ?? StateStorage(p.pointee.initial)
        p.pointee.storage = storage
        return storage
    }
}
