import Foundation

/// A method to call later: what `#selector` gives on macOS. The sources say `Selector(…)` here (see Tools/adapt.py).
public struct Selector: Hashable, @unchecked Sendable {
    let name: String
    /// On its target, with what sends it.
    let call: @MainActor (AnyObject?, Any?) -> Void

    init(name: String, call: @escaping @MainActor (AnyObject?, Any?) -> Void) { self.name = name; self.call = call }
    init(command: String) { self.init(name: command) { _, _ in } }

    public init<T: AnyObject>(_ method: @escaping @MainActor (T) -> @MainActor () -> Void, id: String = #fileID, line: Int = #line, column: Int = #column) {
        self.init(name: "\(id):\(line):\(column)") { target, _ in (target as? T).map { method($0)() } }
    }
    public init<T: AnyObject, A>(_ method: @escaping @MainActor (T) -> @MainActor (A) -> Void, id: String = #fileID, line: Int = #line, column: Int = #column) {
        self.init(name: "\(id):\(line):\(column)") { target, sender in if let target = target as? T, let sender = sender as? A { method(target)(sender) } }
    }
    public init(_ method: @escaping @MainActor () -> Void, id: String = #fileID, line: Int = #line, column: Int = #column) {
        self.init(name: "\(id):\(line):\(column)") { _, _ in method() }
    }
    public init<A>(_ method: @escaping @MainActor (A) -> Void, id: String = #fileID, line: Int = #line, column: Int = #column) {
        self.init(name: "\(id):\(line):\(column)") { _, sender in if let sender = sender as? A { method(sender) } }
    }
    public static func == (a: Selector, b: Selector) -> Bool { a.name == b.name }
    public func hash(into hasher: inout Hasher) { hasher.combine(name) }

    // The commands of the keyboard, in text.
    public static let insertNewline = Selector(command: "insertNewline"), insertTab = Selector(command: "insertTab"), insertBacktab = Selector(command: "insertBacktab"), cancelOperation = Selector(command: "cancelOperation")
    public static let moveUp = Selector(command: "moveUp"), moveDown = Selector(command: "moveDown"), deleteBackward = Selector(command: "deleteBackward")
}

extension NotificationCenter {
    @MainActor public func addObserver(_ observer: AnyObject, selector: Selector, name: Notification.Name?, object: Any?) {
        // Watches without keeping it: gone with it.
        let box = Watcher(observer: observer, selector: selector)
        box.token = addObserver(forName: name, object: object, queue: nil) { [weak self] note in
            nonisolated(unsafe) let note = note
            MainActor.assumeIsolated {
                guard let observer = box.observer else { box.token.map { self?.removeObserver($0) }; return }
                box.selector.call(observer, note)
            }
        }
    }
    @MainActor private final class Watcher {
        weak var observer: AnyObject?
        let selector: Selector
        var token: (any NSObjectProtocol)?
        init(observer: AnyObject, selector: Selector) { self.observer = observer; self.selector = selector }
    }
}
