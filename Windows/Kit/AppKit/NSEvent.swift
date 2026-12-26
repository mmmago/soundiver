import Foundation
import SDPlatform

public final class NSEvent: NSObject {
    public enum EventType: UInt, Sendable {
        case leftMouseDown = 1, leftMouseUp, rightMouseDown, rightMouseUp, mouseMoved, leftMouseDragged, rightMouseDragged, mouseEntered, mouseExited, keyDown, keyUp, flagsChanged
        case appKitDefined, systemDefined, applicationDefined, periodic, cursorUpdate, scrollWheel = 22, otherMouseDown = 25, otherMouseUp, otherMouseDragged, magnify = 30, smartMagnify = 32
    }
    public struct EventTypeMask: OptionSet, Sendable {
        public let rawValue: UInt64
        public init(rawValue: UInt64) { self.rawValue = rawValue }
        public init(type: EventType) { rawValue = 1 << UInt64(type.rawValue) }
        private static func of(_ type: EventType) -> Self { Self(type: type) }
        public static let leftMouseDown = of(.leftMouseDown), leftMouseUp = of(.leftMouseUp), rightMouseDown = of(.rightMouseDown), rightMouseUp = of(.rightMouseUp), mouseMoved = of(.mouseMoved)
        public static let leftMouseDragged = of(.leftMouseDragged), rightMouseDragged = of(.rightMouseDragged), mouseEntered = of(.mouseEntered), mouseExited = of(.mouseExited)
        public static let keyDown = of(.keyDown), keyUp = of(.keyUp), flagsChanged = of(.flagsChanged), scrollWheel = of(.scrollWheel), magnify = of(.magnify)
        public static let otherMouseDown = of(.otherMouseDown), otherMouseUp = of(.otherMouseUp), otherMouseDragged = of(.otherMouseDragged), any = Self(rawValue: .max)
    }
    /// Ctrl is ⌘, Alt is ⌥, and the Windows key ⌃.
    public struct ModifierFlags: OptionSet, Hashable, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let capsLock = Self(rawValue: 1 << 16), shift = Self(rawValue: 1 << 17), control = Self(rawValue: 1 << 18), option = Self(rawValue: 1 << 19), command = Self(rawValue: 1 << 20)
        public static let numericPad = Self(rawValue: 1 << 21), help = Self(rawValue: 1 << 22), function = Self(rawValue: 1 << 23), deviceIndependentFlagsMask = Self(rawValue: 0xFFFF0000)
        init(windows m: Int32) {
            var flags: Self = []
            if m & 1 != 0 { flags.insert(.shift) }
            if m & 2 != 0 { flags.insert(.command) }
            if m & 4 != 0 { flags.insert(.option) }
            if m & 8 != 0 { flags.insert(.control) }
            if m & 16 != 0 { flags.insert(.capsLock) }
            self = flags
        }
    }
    public struct Phase: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let began = Self(rawValue: 1), changed = Self(rawValue: 4), ended = Self(rawValue: 8), cancelled = Self(rawValue: 16)
    }
    public struct SpecialKey: RawRepresentable, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public var unicodeScalar: Unicode.Scalar { Unicode.Scalar(UInt32(rawValue)) ?? " " }
        public static let upArrow = Self(rawValue: 0xF700), downArrow = Self(rawValue: 0xF701), leftArrow = Self(rawValue: 0xF702), rightArrow = Self(rawValue: 0xF703)
        public static let deleteForward = Self(rawValue: 0xF728), home = Self(rawValue: 0xF729), end = Self(rawValue: 0xF72B), pageUp = Self(rawValue: 0xF72C), pageDown = Self(rawValue: 0xF72D)
        public static let f1 = Self(rawValue: 0xF704), f2 = Self(rawValue: 0xF705), f3 = Self(rawValue: 0xF706), f4 = Self(rawValue: 0xF707), f5 = Self(rawValue: 0xF708), f6 = Self(rawValue: 0xF709)
        public static let f7 = Self(rawValue: 0xF70A), f8 = Self(rawValue: 0xF70B), f9 = Self(rawValue: 0xF70C), f10 = Self(rawValue: 0xF70D), f11 = Self(rawValue: 0xF70E), f12 = Self(rawValue: 0xF70F)
        public static let carriageReturn = Self(rawValue: 0x0D), enter = Self(rawValue: 0x03), tab = Self(rawValue: 0x09), backTab = Self(rawValue: 0x19), delete = Self(rawValue: 0x7F), backspace = Self(rawValue: 0x08)
    }

    public let type: EventType
    public let locationInWindow: NSPoint
    public let modifierFlags: ModifierFlags
    public let timestamp: TimeInterval
    public let eventNumber: Int
    @MainActor public var window: NSWindow? { windowReference }
    nonisolated(unsafe) weak var windowReference: NSWindow?
    public internal(set) var clickCount = 0, buttonNumber = 0
    public internal(set) var keyCode: UInt16 = 0
    public internal(set) var characters: String?, charactersIgnoringModifiers: String?
    public internal(set) var isARepeat = false
    /// What it writes in a text.
    var typed = ""
    public internal(set) var scrollingDeltaX: CGFloat = 0, scrollingDeltaY: CGFloat = 0, hasPreciseScrollingDeltas = false
    public internal(set) var magnification: CGFloat = 0
    public internal(set) var phase: Phase = [], momentumPhase: Phase = []
    public internal(set) var trackingArea: NSTrackingArea?
    public var deltaX: CGFloat { scrollingDeltaX }
    public var deltaY: CGFloat { scrollingDeltaY }
    public var pressure: Float { 1 }

    init(type: EventType, location: NSPoint, modifiers: ModifierFlags, window: NSWindow?, time: TimeInterval = sd_time(), number: Int = 0) {
        self.type = type
        locationInWindow = location
        modifierFlags = modifiers
        timestamp = time
        eventNumber = number
        windowReference = window
    }

    /// What the key types with only these modifiers.
    public func characters(byApplyingModifiers modifiers: ModifierFlags) -> String? {
        guard let scan = KeyCodes.scan(mac: keyCode) else { return nil }
        let character = sd_key_character(sd_key_for_scan(scan), scan, modifiers.contains(.shift))
        return character == 0 ? nil : String(utf16CodeUnits: [character], count: 1)
    }

    public var specialKey: SpecialKey? {
        guard type == .keyDown || type == .keyUp, let scalar = charactersIgnoringModifiers?.unicodeScalars.first else { return nil }
        let value = Int(scalar.value)
        return (0xF700...0xF747).contains(value) || [0x0D, 0x03, 0x09, 0x19, 0x7F, 0x08].contains(value) ? SpecialKey(rawValue: value) : nil
    }

    @MainActor public static func mouseEvent(with type: EventType, location: NSPoint, modifierFlags: ModifierFlags, timestamp: TimeInterval, windowNumber: Int, context: NSGraphicsContext?,
                                             eventNumber: Int, clickCount: Int, pressure: Float) -> NSEvent? {
        let event = NSEvent(type: type, location: location, modifiers: modifierFlags, window: NSApp.windows.first { $0.windowNumber == windowNumber }, time: timestamp, number: eventNumber)
        event.clickCount = clickCount
        return event
    }
    @MainActor public static func enterExitEvent(with type: EventType, location: NSPoint, modifierFlags: ModifierFlags, timestamp: TimeInterval, windowNumber: Int, context: NSGraphicsContext?,
                                                 eventNumber: Int, trackingNumber: Int, userData: UnsafeMutableRawPointer?) -> NSEvent? {
        NSEvent(type: type, location: location, modifiers: modifierFlags, window: NSApp.windows.first { $0.windowNumber == windowNumber }, time: timestamp, number: eventNumber)
    }
    @MainActor public static func keyEvent(with type: EventType, location: NSPoint, modifierFlags: ModifierFlags, timestamp: TimeInterval, windowNumber: Int, context: NSGraphicsContext?,
                                           characters: String, charactersIgnoringModifiers: String, isARepeat: Bool, keyCode: UInt16) -> NSEvent? {
        let event = NSEvent(type: type, location: location, modifiers: modifierFlags, window: NSApp.windows.first { $0.windowNumber == windowNumber }, time: timestamp)
        event.characters = characters
        event.charactersIgnoringModifiers = charactersIgnoringModifiers
        event.isARepeat = isARepeat
        event.keyCode = keyCode
        return event
    }

    public static var modifierFlags: ModifierFlags { ModifierFlags(windows: sd_modifiers()) }
    @MainActor public static var mouseLocation: NSPoint { NSScreen.flipped(CGPoint(sd_mouse_location())) }
    public static var pressedMouseButtons: Int { Int(sd_mouse_buttons()) }
    public static var doubleClickInterval: TimeInterval { sd_double_click_time() }

    // MARK: Monitors

    final class Monitor { let mask: EventTypeMask, handler: (NSEvent) -> NSEvent?
        init(mask: EventTypeMask, handler: @escaping (NSEvent) -> NSEvent?) { self.mask = mask; self.handler = handler }
    }
    nonisolated(unsafe) static var monitors: [Monitor] = []
    public static func addLocalMonitorForEvents(matching mask: EventTypeMask, handler: @escaping (NSEvent) -> NSEvent?) -> Any? {
        let monitor = Monitor(mask: mask, handler: handler)
        monitors.append(monitor)
        return monitor
    }
    public static func removeMonitor(_ monitor: Any) { monitors.removeAll { $0 === monitor as AnyObject } }
}

/// The keys by their place, as macOS numbers them.
enum KeyCodes {
    /// Of the scan codes from 0x01 to 0x58.
    private static let plain: [UInt8] = [
        0x35, 0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1A, 0x1C, 0x19, 0x1D, 0x1B, 0x18, 0x33, 0x30, 0x0C, 0x0D, 0x0E, 0x0F, 0x11, 0x10, 0x20, 0x22, 0x1F, 0x23, 0x21, 0x1E, 0x24, 0x3B, 0x00, 0x01, 0x02,
        0x03, 0x05, 0x04, 0x26, 0x28, 0x25, 0x29, 0x27, 0x32, 0x38, 0x2A, 0x06, 0x07, 0x08, 0x09, 0x0B, 0x2D, 0x2E, 0x2B, 0x2F, 0x2C, 0x3C, 0x43, 0x3A, 0x31, 0x39, 0x7A, 0x78, 0x63, 0x76, 0x60, 0x61,
        0x62, 0x64, 0x65, 0x6D, 0x47, 0x6B, 0x59, 0x5B, 0x5C, 0x4E, 0x56, 0x57, 0x58, 0x45, 0x53, 0x54, 0x55, 0x52, 0x41, 0xFF, 0xFF, 0x0A, 0x67, 0x6F,
    ]
    private static let extended: [Int32: UInt8] = [0x1C: 0x4C, 0x1D: 0x3E, 0x35: 0x4B, 0x38: 0x3D, 0x47: 0x73, 0x48: 0x7E, 0x49: 0x74, 0x4B: 0x7B, 0x4D: 0x7C, 0x4F: 0x77, 0x50: 0x7D, 0x51: 0x79, 0x52: 0x72, 0x53: 0x75]
    /// What macOS gives as the character of a key that types nothing, by its virtual key in Windows.
    private static let special: [Int32: Int] = [0x26: 0xF700, 0x28: 0xF701, 0x25: 0xF702, 0x27: 0xF703, 0x2E: 0xF728, 0x24: 0xF729, 0x23: 0xF72B, 0x21: 0xF72C, 0x22: 0xF72D, 0x0D: 0x0D, 0x09: 0x09, 0x08: 0x7F, 0x1B: 0x1B, 0x20: 0x20]

    static func mac(scan: Int32, isExtended: Bool) -> UInt16 {
        if isExtended { return UInt16(extended[scan] ?? 0xFF) }
        return plain.indices.contains(Int(scan) - 1) ? UInt16(plain[Int(scan) - 1]) : 0xFF
    }
    /// The scan code of one of macOS's keys, to know what the layout writes there.
    static func scan(mac code: UInt16) -> Int32? { plain.firstIndex(of: UInt8(truncatingIfNeeded: code)).map { Int32($0 + 1) } }
    static func character(key: Int32, scan: Int32, isExtended: Bool, isShifted: Bool) -> String {
        if key == 0x0D, isExtended { return "\u{3}" }
        if key == 0x09, isShifted { return "\u{19}" }
        if let value = special[key] { return String(UnicodeScalar(UInt32(value))!) }
        if (0x70...0x7B).contains(key) { return String(UnicodeScalar(UInt32(0xF704 + key - 0x70))!) }
        let typed = sd_key_character(key, scan, isShifted)
        return typed == 0 ? "" : UnicodeScalar(typed).map { String(Character($0)) } ?? ""
    }
}

@MainActor public final class NSTrackingArea: NSObject {
    public struct Options: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let mouseEnteredAndExited = Self(rawValue: 1), mouseMoved = Self(rawValue: 2), cursorUpdate = Self(rawValue: 4), activeWhenFirstResponder = Self(rawValue: 0x10)
        public static let activeInKeyWindow = Self(rawValue: 0x20), activeInActiveApp = Self(rawValue: 0x40), activeAlways = Self(rawValue: 0x80), assumeInside = Self(rawValue: 0x100)
        public static let inVisibleRect = Self(rawValue: 0x200), enabledDuringMouseDrag = Self(rawValue: 0x400)
    }
    public let rect: NSRect, options: Options, userInfo: [AnyHashable: Any]?
    weak var ownerReference: NSResponder?
    public var owner: AnyObject? { ownerReference }
    var isInside = false
    public init(rect: NSRect, options: Options, owner: Any?, userInfo: [AnyHashable: Any]? = nil) {
        self.rect = rect; self.options = options; self.userInfo = userInfo
        ownerReference = owner as? NSResponder
    }
}
