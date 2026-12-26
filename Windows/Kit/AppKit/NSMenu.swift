import Foundation
import SDPlatform

@MainActor public protocol NSMenuDelegate: AnyObject {
    func menuNeedsUpdate(_ menu: NSMenu)
    func menuWillOpen(_ menu: NSMenu)
    func menuDidClose(_ menu: NSMenu)
}
extension NSMenuDelegate {
    public func menuNeedsUpdate(_ menu: NSMenu) {}
    public func menuWillOpen(_ menu: NSMenu) {}
    public func menuDidClose(_ menu: NSMenu) {}
}

@MainActor open class NSMenuItem: NSObject {
    // Those that the app reads outside of the main actor, on the main thread, are `nonisolated(unsafe)`.
    nonisolated(unsafe) public var title: String
    public var action: Selector?
    public weak var target: AnyObject?
    nonisolated(unsafe) public var keyEquivalent: String
    nonisolated(unsafe) public var keyEquivalentModifierMask: NSEvent.ModifierFlags = .command
    public var state = NSControl.StateValue.off
    public var isEnabled = true
    nonisolated(unsafe) public var isHidden = false
    nonisolated(unsafe) public var submenu: NSMenu? { didSet { MainActor.assumeIsolated { submenu?.supermenu = menu } } }
    public internal(set) weak var menu: NSMenu?
    public var representedObject: Any?
    public var tag = 0
    public var image: NSImage?
    public var toolTip: String?
    public var indentationLevel = 0
    public var isAlternate = false
    nonisolated(unsafe) public var allowsKeyEquivalentWhenHidden = false
    public var attributedTitle: NSAttributedString?
    public private(set) var isSeparatorItem = false
    public private(set) var isSectionHeader = false
    /// What a SwiftUI button does, in place of an action.
    var handler: (() -> Void)?

    public init(title: String, action: Selector?, keyEquivalent: String) { self.title = title; self.action = action; self.keyEquivalent = keyEquivalent; super.init() }
    public convenience override init() { self.init(title: "", action: nil, keyEquivalent: "") }
    public static func separator() -> NSMenuItem { let item = NSMenuItem(); item.isSeparatorItem = true; return item }
    public static func sectionHeader(title: String) -> NSMenuItem { let item = NSMenuItem(title: title, action: nil, keyEquivalent: ""); item.isSectionHeader = true; return item }

    var canBeChosen: Bool { !isSeparatorItem && !isSectionHeader && isEnabled && (submenu != nil || action != nil || handler != nil) }
    func perform() { if let handler { handler() } else if let action { action.call(target ?? NSApp.keyWindow?.firstResponder, self) } }
    var shortcutText: String { keyEquivalent.isEmpty ? "" : KeyNames.text(keyEquivalent, keyEquivalentModifierMask) }
}

@MainActor open class NSMenu: NSObject {
    public nonisolated static let didBeginTrackingNotification = Notification.Name("NSMenuDidBeginTracking"), didEndTrackingNotification = Notification.Name("NSMenuDidEndTracking")
    public var title: String
    nonisolated(unsafe) public private(set) var items: [NSMenuItem] = []
    public weak var delegate: (any NSMenuDelegate)?
    public weak var supermenu: NSMenu?
    public var autoenablesItems = true
    public var minimumWidth: CGFloat = 0
    public var font: NSFont?
    /// Fills it before it's shown, for those of SwiftUI.
    var prepare: (() -> Void)?

    public init(title: String) { self.title = title; super.init() }
    public convenience override init() { self.init(title: "") }
    public required init(coder: NSCoder) { fatalError() }

    public func addItem(_ item: NSMenuItem) { insertItem(item, at: items.count) }
    @discardableResult public func addItem(withTitle title: String, action: Selector?, keyEquivalent: String) -> NSMenuItem { let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent); addItem(item); return item }
    public func insertItem(_ item: NSMenuItem, at index: Int) { item.menu = self; item.submenu?.supermenu = self; items.insert(item, at: index) }
    public func removeItem(_ item: NSMenuItem) { items.removeAll { $0 === item } }
    public func removeAllItems() { items = [] }
    public func item(at index: Int) -> NSMenuItem? { items.indices.contains(index) ? items[index] : nil }
    public func item(withTitle title: String) -> NSMenuItem? { items.first { $0.title == title } }
    public func index(of item: NSMenuItem) -> Int { items.firstIndex { $0 === item } ?? -1 }
    public var numberOfItems: Int { items.count }
    public func setSubmenu(_ menu: NSMenu?, for item: NSMenuItem) { item.submenu = menu }
    public func update() { prepare?(); delegate?.menuNeedsUpdate(self) }

    /// The shortcuts of the menus, also of those that have never been opened.
    public func performKeyEquivalent(with event: NSEvent) -> Bool {
        update()
        let mask: NSEvent.ModifierFlags = [.command, .option, .shift, .control], flags = event.modifierFlags.intersection(mask)
        for item in items {
            if let submenu = item.submenu { if submenu.performKeyEquivalent(with: event) { return true }; continue }
            guard !item.keyEquivalent.isEmpty, item.canBeChosen, let typed = event.charactersIgnoringModifiers, !typed.isEmpty else { continue }
            var wanted = item.keyEquivalentModifierMask.intersection(mask)
            if item.keyEquivalent != item.keyEquivalent.lowercased() { wanted.insert(.shift) }
            if typed.lowercased() == item.keyEquivalent.lowercased(), wanted == flags { item.perform(); return true }
        }
        return false
    }

    /// `location` is the top left corner of `item`, or of the menu.
    @discardableResult public func popUp(positioning item: NSMenuItem?, at location: NSPoint, in view: NSView?) -> Bool {
        guard let view, let window = view.window else { return false }
        let root = view.toRoot(location), origin = sd_window_frame(window.sd)
        return MenuSession(menu: self, owner: window).run(at: CGPoint(x: origin.x + root.x, y: origin.y + window.stripHeight + root.y), over: item, width: 0) != nil
    }
    public static func popUpContextMenu(_ menu: NSMenu, with event: NSEvent, for view: NSView) {
        guard let window = view.window else { return }
        let origin = sd_window_frame(window.sd)
        _ = MenuSession(menu: menu, owner: window).run(at: CGPoint(x: origin.x + event.locationInWindow.x, y: origin.y + origin.height - event.locationInWindow.y), over: nil, width: 0)
    }
    public func cancelTracking() { MenuSession.current?.cancel() }
}

/// The keys as Windows writes them.
public enum KeyNames {
    static func text(_ key: String, _ flags: NSEvent.ModifierFlags) -> String {
        var parts: [String] = []
        if flags.contains(.command) { parts.append("Ctrl") }
        if flags.contains(.control) { parts.append("Win") }
        if flags.contains(.option) { parts.append("Alt") }
        if flags.contains(.shift) || key != key.lowercased() { parts.append("Shift") }
        let name = switch key.unicodeScalars.first?.value {
        case 0xF700: "↑"; case 0xF701: "↓"; case 0xF702: "←"; case 0xF703: "→"; case 0xF728: "Del"; case 0x7F, 0x08: "Backspace"; case 0x0D, 0x03: "Enter"; case 0x1B: "Esc"; case 0x09: "Tab"; case 0x20: "Space"
        case .some(let v) where (0xF704...0xF70F).contains(v): "F\(v - 0xF703)"
        default: key.uppercased()
        }
        return (parts + [name]).joined(separator: "+")
    }
    private static let glyphs: [Character: String] = ["⌘": "Ctrl", "⌥": "Alt", "⇧": "Shift", "⌃": "Win"]
    /// "⇧⌘Z" is "Ctrl+Shift+Z" here: in every text the app shows.
    public static func translated(_ text: String) -> String {
        guard text.contains(where: { glyphs[$0] != nil || $0 == "⌫" || $0 == "⌦" }) else { return text }
        var out = "", keys: Set<Character> = []
        func flush(_ next: Character?) {
            guard !keys.isEmpty else { return }
            let names = "⌘⌃⌥⇧".filter(keys.contains).compactMap { glyphs[$0] }.joined(separator: "+")
            // "⌘-drag" and "⌘ over it" stay as they're written, "⌘Z" gets a "+".
            out += names + (next.map { $0.isLetter || $0.isNumber || "←→↑↓⌫⌦+".contains($0) } == true ? "+" : "")
            keys = []
        }
        for c in text {
            if glyphs[c] != nil { keys.insert(c); continue }
            flush(c)
            switch c { case "⌫": out += "Backspace"; case "⌦": out += "Del"; default: out.append(c) }
        }
        flush(nil)
        return out
    }
}

/// A menu and those it opens, on top of everything until something is chosen or clicked elsewhere.
@MainActor final class MenuSession {
    static var current: MenuSession?
    private let root: NSMenu
    private let owner: NSWindow
    private var panels: [MenuPanel] = []
    private var isDone = false
    /// Whether the mouse was pressed since the menu is there: until then, it's still held from what opened it.
    private var isPressedAgain = false
    private var chosen: NSMenuItem?
    /// Of the title strip: the mouse on another title opens that one.
    var movedOutside: ((CGPoint) -> Bool)?

    init(menu: NSMenu, owner: NSWindow) { root = menu; self.owner = owner }
    func cancel() { isDone = true }

    /// `place` is on the screen, in points, y down. Performs what was chosen, once the menu is gone.
    func run(at place: CGPoint, over item: NSMenuItem?, width: CGFloat) -> NSMenuItem? {
        guard Self.current == nil else { return nil }
        Self.current = self
        Tooltip.hide()
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: root)
        open(root, at: place, over: item, width: width, beside: nil)
        guard !panels.isEmpty else { Self.current = nil; return nil }
        let startedAt = sd_time(), pressedAt = CGPoint(sd_mouse_location())
        while !isDone {
            guard let event = NSApp.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.25), inMode: .eventTracking, dequeue: true) else {
                if !NSApp.isActive, NSApp.keyWindow == nil, sd_time() - startedAt > 0.5 { break }
                continue
            }
            handle(event, isFirstRelease: sd_time() - startedAt < 0.3 || hypot(CGPoint(sd_mouse_location()).x - pressedAt.x, CGPoint(sd_mouse_location()).y - pressedAt.y) < 4)
        }
        for panel in panels.reversed() { panel.close() }
        panels = []
        Self.current = nil
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: root)
        root.delegate?.menuDidClose(root)
        chosen?.perform()
        return chosen
    }

    private func open(_ menu: NSMenu, at place: CGPoint, over item: NSMenuItem?, width: CGFloat, beside parent: MenuPanel?) {
        menu.update()
        menu.delegate?.menuWillOpen(menu)
        guard menu.items.contains(where: { !$0.isHidden }) else { return }
        let panel = MenuPanel(menu: menu, owner: owner, minimumWidth: max(width, menu.minimumWidth))
        panel.show(at: place, over: item, beside: parent)
        panels.append(panel)
    }
    private func closePanels(after index: Int) { while panels.count > index + 1 { panels.removeLast().close() } }

    private func handle(_ event: NSEvent, isFirstRelease: Bool) {
        let mouse = CGPoint(sd_mouse_location())
        switch event.type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .mouseExited:
            if let index = panels.lastIndex(where: { $0.contains(mouse) }) { highlight(panels[index].item(at: mouse), in: index) } else if movedOutside?(mouse) == true { isDone = true }
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: isPressedAgain = true; if !panels.contains(where: { $0.contains(mouse) }) { isDone = true }
        case .leftMouseUp, .rightMouseUp:
            guard let index = panels.lastIndex(where: { $0.contains(mouse) }) else { return }
            // A click opens it and lets it open; held, dragged and released on an item, it chooses that one.
            if isPressedAgain || !isFirstRelease, let item = panels[index].item(at: mouse) { choose(item, in: index, byKey: false) }
        case .scrollWheel: if let panel = panels.last(where: { $0.contains(mouse) }) { panel.scroll(by: -event.scrollingDeltaY) }
        case .keyDown: key(event)
        default: break
        }
    }
    private func highlight(_ item: NSMenuItem?, in index: Int) {
        guard panels[index].highlighted !== item else { return }
        panels[index].highlighted = item
        closePanels(after: index)
        if let submenu = item?.submenu, item?.isEnabled == true { open(submenu, at: panels[index].besidePlace(of: item!), over: nil, width: 0, beside: panels[index]) }
    }
    private func choose(_ item: NSMenuItem, in index: Int, byKey: Bool) {
        guard item.canBeChosen else { return }
        if item.submenu != nil { highlight(item, in: index); if byKey, panels.count > index + 1 { move(1, in: index + 1) }; return }
        chosen = item
        isDone = true
    }
    private func move(_ step: Int, in index: Int) {
        let items = panels[index].menu.items.filter { $0.canBeChosen && !$0.isHidden }
        guard !items.isEmpty else { return }
        let now = items.firstIndex { $0 === panels[index].highlighted }
        panels[index].highlighted = items[now.map { ($0 + step + items.count) % items.count } ?? (step > 0 ? 0 : items.count - 1)]
        panels[index].reveal()
        closePanels(after: index)
    }
    private func key(_ event: NSEvent) {
        let last = panels.count - 1
        switch event.specialKey {
        case .downArrow?: move(1, in: last)
        case .upArrow?: move(-1, in: last)
        case .rightArrow?: if let item = panels[last].highlighted, item.submenu != nil { choose(item, in: last, byKey: true) }
        case .leftArrow?: if last > 0 { closePanels(after: last - 1) }
        case .carriageReturn?, .enter?: if let item = panels[last].highlighted { choose(item, in: last, byKey: true) }
        default:
            if event.keyCode == 0x35 { if last > 0 { closePanels(after: last - 1) } else { isDone = true }; return }
            if event.keyCode == 0x31, let item = panels[last].highlighted { choose(item, in: last, byKey: true); return }
            // To the next one that starts with that letter.
            guard let letter = event.characters?.lowercased(), !letter.isEmpty else { return }
            let items = panels[last].menu.items.filter { $0.canBeChosen && !$0.isHidden }, after = items.firstIndex { $0 === panels[last].highlighted }.map { $0 + 1 } ?? 0
            if let next = (items[after...] + items[..<after]).first(where: { $0.title.lowercased().hasPrefix(letter) }) { panels[last].highlighted = next; panels[last].reveal() }
        }
    }
}

@MainActor private final class MenuPanel {
    let menu: NSMenu
    private let window: NSWindow
    private let view: MenuView
    var highlighted: NSMenuItem? { get { view.highlighted } set { view.highlighted = newValue; view.needsDisplay = true } }

    init(menu: NSMenu, owner: NSWindow, minimumWidth: CGFloat) {
        self.menu = menu
        // As on macOS, no line at an end, nor two in a row.
        var shown: [NSMenuItem] = []
        for item in menu.items where !item.isHidden && !(item.isSeparatorItem && shown.last?.isSeparatorItem ?? true) { shown.append(item) }
        if shown.last?.isSeparatorItem == true { shown.removeLast() }
        view = MenuView(items: shown, minimumWidth: minimumWidth)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: view.frame.size), styleMask: .borderless, kind: .menu, owner: owner)
        window.appearance = owner.effectiveAppearance
        window.backgroundColor = NSColor(name: nil) { $0.isDark ? NSColor(white: 0.17, alpha: 1) : NSColor(white: 0.965, alpha: 1) }
    }
    private var frame: CGRect { CGRect(sd_window_frame(window.sd)) }
    func show(at place: CGPoint, over item: NSMenuItem?, beside parent: MenuPanel?) {
        let screen = CGRect(sd_screen_frame(window.parent?.sd)).insetBy(dx: 4, dy: 4)
        var size = view.frame.size, origin = place
        if let item, let row = view.rect(of: item) { origin.y -= row.minY }
        size.height = min(size.height, screen.height)
        if origin.x + size.width > screen.maxX { origin.x = parent.map { $0.frame.minX - size.width + 4 } ?? screen.maxX - size.width }
        if origin.y + size.height > screen.maxY { origin.y = item == nil && parent == nil && place.y - size.height - 24 > screen.minY && false ? place.y - size.height : screen.maxY - size.height }
        origin.x = max(origin.x, screen.minX); origin.y = max(origin.y, screen.minY)
        sd_window_set_frame(window.sd, SDRect(x: origin.x, y: origin.y, width: size.width, height: size.height))
        window.contentView = view
        view.offset = 0
        window.orderFront(nil)
    }
    func close() { menu.delegate?.menuDidClose(menu); window.orderOut(nil); window.destroy() }
    func contains(_ p: CGPoint) -> Bool { let s = window.backingScaleFactor; return frame.contains(CGPoint(x: p.x / s, y: p.y / s)) }
    func item(at p: CGPoint) -> NSMenuItem? { let s = window.backingScaleFactor; return view.item(at: CGPoint(x: p.x / s - frame.minX, y: p.y / s - frame.minY)) }
    func besidePlace(of item: NSMenuItem) -> CGPoint { CGPoint(x: frame.maxX - 3, y: frame.minY + (view.rect(of: item)?.minY ?? 0) - MenuView.margin) }
    func scroll(by delta: CGFloat) { view.offset = min(max(0, view.offset + delta), max(0, view.whole - view.frame.height)); view.needsDisplay = true }
    func reveal() { if let item = highlighted, let row = view.rect(of: item) { if row.minY < 0 { scroll(by: row.minY - 6) } else if row.maxY > view.frame.height { scroll(by: row.maxY - view.frame.height + 6) } } }
}

private final class MenuView: NSView {
    static let margin: CGFloat = 5
    private let items: [NSMenuItem]
    private var rows: [CGRect] = []
    var highlighted: NSMenuItem?
    var offset: CGFloat = 0
    let whole: CGFloat
    private let hasStates, hasImages: Bool
    override var isFlipped: Bool { true }

    init(items: [NSMenuItem], minimumWidth: CGFloat) {
        self.items = items
        hasStates = items.contains { $0.state != .off }
        hasImages = items.contains { $0.image != nil }
        let lead: CGFloat = 12 + (hasStates ? 18 : 0) + (hasImages ? 22 : 0)
        var width = minimumWidth, y = Self.margin, heights: [CGFloat] = []
        for item in items {
            let height: CGFloat = item.isSeparatorItem ? 11 : item.isSectionHeader ? 22 : 24
            heights.append(height)
            guard !item.isSeparatorItem else { continue }
            let title = KeyNames.translated(item.title).size(withAttributes: [.font: NSFont.menuFont(ofSize: item.isSectionHeader ? 11 : 13)]).width
            let shortcut = item.shortcutText.isEmpty ? 0 : item.shortcutText.size(withAttributes: [.font: NSFont.menuFont(ofSize: 12)]).width + 28
            width = max(width, lead + CGFloat(item.indentationLevel) * 14 + title + shortcut + (item.submenu != nil ? 34 : 18) + 2 * Self.margin)
        }
        width = min(width.rounded(.up), 620)
        for height in heights { rows.append(CGRect(x: Self.margin, y: y, width: width - 2 * Self.margin, height: height)); y += height }
        whole = y + Self.margin
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: whole))
    }
    override init(frame: NSRect) { fatalError() }
    required init?(coder: NSCoder) { fatalError() }

    func rect(of item: NSMenuItem) -> CGRect? { items.firstIndex { $0 === item }.map { rows[$0].offsetBy(dx: 0, dy: -offset) } }
    func item(at p: CGPoint) -> NSMenuItem? { rows.firstIndex { $0.offsetBy(dx: 0, dy: -offset).contains(p) }.map { items[$0] }.flatMap { $0.canBeChosen ? $0 : nil } }

    override func draw(_ dirtyRect: NSRect) {
        for (item, whole) in zip(items, rows) {
            let row = whole.offsetBy(dx: 0, dy: -offset)
            guard row.maxY > 0, row.minY < bounds.height else { continue }
            if item.isSeparatorItem { NSColor.separatorColor.setFill(); CGRect(x: row.minX + 8, y: row.midY - 0.5, width: row.width - 16, height: 1).fill(); continue }
            let isLit = item === highlighted && item.canBeChosen
            if isLit { NSColor.controlAccentColor.setFill(); NSBezierPath(roundedRect: row, xRadius: 5, yRadius: 5).fill() }
            let color: NSColor = isLit ? .white : item.isSectionHeader ? .secondaryLabelColor : item.canBeChosen ? .labelColor : .tertiaryLabelColor
            var x = row.minX + 10
            if hasStates {
                if item.state == .on { NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?.show(in: CGRect(x: x - 3, y: row.midY - 7, width: 14, height: 14), color: color) }
                if item.state == .mixed { color.setFill(); CGRect(x: x, y: row.midY - 1, width: 8, height: 2).fill() }
                x += 18
            }
            if hasImages { item.image?.show(in: CGRect(x: x, y: row.midY - 8, width: 16, height: 16), color: color); x += 22 }
            x += CGFloat(item.indentationLevel) * 14
            let font = NSFont.menuFont(ofSize: item.isSectionHeader ? 11 : 13), title = KeyNames.translated(item.title), size = title.size(withAttributes: [.font: font])
            title.draw(in: CGRect(x: x, y: row.midY - size.height / 2, width: row.maxX - x - (item.submenu != nil ? 22 : 8), height: size.height), withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: Self.cut])
            if item.submenu != nil { NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?.show(in: CGRect(x: row.maxX - 19, y: row.midY - 7, width: 14, height: 14), color: isLit ? .white : .secondaryLabelColor) }
            let shortcut = item.shortcutText
            if !shortcut.isEmpty {
                let size = shortcut.size(withAttributes: [.font: NSFont.menuFont(ofSize: 12)])
                shortcut.draw(at: CGPoint(x: row.maxX - size.width - 10, y: row.midY - size.height / 2), withAttributes: [.font: NSFont.menuFont(ofSize: 12), .foregroundColor: isLit ? NSColor.white : .tertiaryLabelColor])
            }
        }
    }
    private static let cut: NSParagraphStyle = { let style = NSMutableParagraphStyle(); style.lineBreakMode = .byTruncatingTail; return style }()
}

extension NSImage {
    /// In a flipped view; a template is in `color`.
    @MainActor func show(in rect: CGRect, color: NSColor) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let scale = min(rect.width / max(1, size.width), rect.height / max(1, size.height)), fitted = CGSize(width: size.width * scale, height: size.height * scale)
        context.saveGState()
        context.translateBy(x: rect.midX - fitted.width / 2, y: rect.midY - fitted.height / 2)
        draw(upright: context, size: fitted, color: color.resolved())
        context.restoreGState()
    }
}
