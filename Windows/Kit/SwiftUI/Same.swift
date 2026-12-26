import Foundation
@_spi(Reflection) import Swift

/// What a type knows about being the same as another value of it, before its fields are looked at.
protocol Comparing { func isSame(as other: Self) -> Bool }

/// Whether two values of a view would show the same thing, without asking anything of its type: a body that wouldn't change isn't read again.
/// Two closures are the same when they're the same one: a new one, even of the same line of code, isn't.
enum Same {
    private enum Plan { case skipped, comparing(any Comparing.Type), equatable(any Equatable.Type), fields([(offset: Int, type: Any.Type)]), bits }
    nonisolated(unsafe) private static var plans: [ObjectIdentifier: Plan] = [:]

    static func of<T>(_ a: T, _ b: T) -> Bool {
        withUnsafePointer(to: a) { a in withUnsafePointer(to: b) { b in same(T.self, UnsafeRawPointer(a), UnsafeRawPointer(b)) } }
    }

    private static func same(_ type: Any.Type, _ a: UnsafeRawPointer, _ b: UnsafeRawPointer) -> Bool {
        func size<T>(_: T.Type) -> Int { MemoryLayout<T>.size }
        if memcmp(a, b, _openExistential(type, do: size)) == 0 { return true }
        switch plan(type) {
        case .skipped: return true
        case .bits: return false
        case .comparing(let type):
            func check<T: Comparing>(_: T.Type) -> Bool { a.assumingMemoryBound(to: T.self).pointee.isSame(as: b.assumingMemoryBound(to: T.self).pointee) }
            return check(type)
        case .equatable(let type):
            func check<T: Equatable>(_: T.Type) -> Bool { a.assumingMemoryBound(to: T.self).pointee == b.assumingMemoryBound(to: T.self).pointee }
            return check(type)
        case .fields(let fields): return fields.allSatisfy { same($0.type, a + $0.offset, b + $0.offset) }
        }
    }

    private static func plan(_ type: Any.Type) -> Plan {
        let id = ObjectIdentifier(type)
        if let known = plans[id] { return known }
        let kind = unsafeBitCast(type, to: UnsafePointer<Int>.self).pointee
        let new: Plan = if type is any LinkedProperty.Type { .skipped } else if let own = type as? any Comparing.Type { .comparing(own) } else if kind == 0 || kind > 0x7FF { .bits } else if let equatable = type as? any Equatable.Type { .equatable(equatable) } else if kind == 0x200 || kind == 0x301 {
            .fields(fields(type).map { ($0.offset, $0.type) })
        } else { .bits }
        plans[id] = new
        return new
    }

    static func fields(_ type: Any.Type) -> [(name: String, offset: Int, type: Any.Type)] {
        var all: [(String, Int, Any.Type)] = []
        _ = _forEachField(of: type) { name, offset, type, _ in all.append((String(cString: name), offset, type)); return true }
        return all
    }
}
