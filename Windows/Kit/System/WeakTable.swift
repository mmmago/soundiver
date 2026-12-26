import Foundation

/// Objects that it doesn't keep.
public final class NSHashTable<Object: AnyObject> {
    private struct Weak { weak var object: Object? }
    private var places: [ObjectIdentifier: Weak] = [:]
    public static func weakObjects() -> NSHashTable<Object> { NSHashTable() }
    public init() {}
    public var allObjects: [Object] { places.values.compactMap(\.object) }
    // A place whose object is gone may have another one's identifier.
    public func contains(_ object: Object) -> Bool { places[ObjectIdentifier(object)]?.object === object }
    public func add(_ object: Object) {
        places = places.filter { $0.value.object != nil }
        places[ObjectIdentifier(object)] = Weak(object: object)
    }
    public func remove(_ object: Object) { places[ObjectIdentifier(object)] = nil }
}
