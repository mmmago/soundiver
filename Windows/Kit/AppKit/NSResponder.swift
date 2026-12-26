import Foundation
import SDPlatform

public typealias NSRectEdge = Edge

@MainActor open class NSResponder {
    public weak var nextResponder: NSResponder?
    public var menu: NSMenu?

    public init() {}
    public required init?(coder: NSCoder) { fatalError() }

    open var acceptsFirstResponder: Bool { false }
    open func becomeFirstResponder() -> Bool { true }
    open func resignFirstResponder() -> Bool { true }

    open func mouseDown(with event: NSEvent) { nextResponder?.mouseDown(with: event) }
    open func mouseUp(with event: NSEvent) { nextResponder?.mouseUp(with: event) }
    open func mouseDragged(with event: NSEvent) { nextResponder?.mouseDragged(with: event) }
    open func rightMouseDown(with event: NSEvent) { nextResponder?.rightMouseDown(with: event) }
    open func rightMouseUp(with event: NSEvent) { nextResponder?.rightMouseUp(with: event) }
    open func rightMouseDragged(with event: NSEvent) { nextResponder?.rightMouseDragged(with: event) }
    open func otherMouseDown(with event: NSEvent) { nextResponder?.otherMouseDown(with: event) }
    open func otherMouseUp(with event: NSEvent) { nextResponder?.otherMouseUp(with: event) }
    open func otherMouseDragged(with event: NSEvent) { nextResponder?.otherMouseDragged(with: event) }
    open func mouseMoved(with event: NSEvent) {}
    open func mouseEntered(with event: NSEvent) {}
    open func mouseExited(with event: NSEvent) {}
    open func cursorUpdate(with event: NSEvent) {}
    open func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
    open func magnify(with event: NSEvent) { nextResponder?.magnify(with: event) }
    open func smartMagnify(with event: NSEvent) { nextResponder?.smartMagnify(with: event) }
    open func keyDown(with event: NSEvent) { if let nextResponder { nextResponder.keyDown(with: event) } }
    open func keyUp(with event: NSEvent) { nextResponder?.keyUp(with: event) }
    open func flagsChanged(with event: NSEvent) { nextResponder?.flagsChanged(with: event) }
    open func performKeyEquivalent(with event: NSEvent) -> Bool { false }
    open func cancelOperation(_ sender: Any?) { nextResponder?.cancelOperation(sender) }
}

/// What assistive apps are told. Not given to Windows yet: kept so that the views say it once.
public enum NSAccessibility {
    public struct Role: RawRepresentable, Hashable, Sendable { public let rawValue: String; public init(rawValue: String) { self.rawValue = rawValue }
        public static let slider = Self(rawValue: "slider"), button = Self(rawValue: "button"), image = Self(rawValue: "image"), group = Self(rawValue: "group"), levelIndicator = Self(rawValue: "levelIndicator"), staticText = Self(rawValue: "text"), layoutItem = Self(rawValue: "layoutItem")
    }
    public struct Notification: Hashable, Sendable { public static let valueChanged = Self() }
    public static func post(element: Any, notification: Notification) {}
}
public enum NSAccessibilityOrientation: Int, Sendable { case unknown, vertical, horizontal }

public struct NSUserInterfaceItemIdentifier: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
}

extension NSResponder: Hashable {
    public nonisolated static func == (a: NSResponder, b: NSResponder) -> Bool { a === b }
    public nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}
