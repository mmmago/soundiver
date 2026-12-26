import Foundation
import SDPlatform

/// The top of a window: its menus (the main one), its title, what moves it, and Windows' three buttons.
@MainActor final class TitleStrip {
    private unowned let window: NSWindow
    var height: CGFloat = 32
    var showsMenus = false, showsTitle = true
    /// Only its buttons, over the content, which has a bar of its own up there.
    var isOver = false { didSet { if isOver != oldValue { window.stripMoved() } } }
    private static let buttonWidth: CGFloat = 46
    private var hoveredButton: Int?
    private var hoveredTitle: Int?
    private var titles: [(rect: CGRect, item: NSMenuItem)] = []

    init(window: NSWindow) { self.window = window }
    func changed() { window.invalidate() }

    private var width: CGFloat { CGFloat(sd_window_frame(window.sd).width) }
    /// From the right: 0 close, 1 maximize, 2 minimize.
    private var buttons: [Int] { [0] + (window.styleMask.contains(.resizable) ? [1] : []) + (window.styleMask.contains(.miniaturizable) ? [2] : []) }
    private func button(at p: CGPoint) -> Int? {
        guard p.x < width else { return nil }
        let place = Int((width - p.x) / Self.buttonWidth)
        return buttons.indices.contains(place) ? buttons[place] : nil
    }
    func hit(_ p: CGPoint) -> Int32 {
        if let index = button(at: p) { return Int32(4 - index) }
        return isOver || titles.contains { $0.rect.contains(p) } ? 0 : 1
    }
    /// Whether the mouse is on it.
    func moved(to p: CGPoint) -> Bool {
        let isOn = p.y < height && p.y >= 0, button = isOn ? button(at: p) : nil, title = isOn ? titles.firstIndex { $0.rect.contains(p) } : nil
        if button != hoveredButton || title != hoveredTitle { hoveredButton = button; hoveredTitle = title; changed() }
        return isOn && (!isOver || button != nil) && NSEvent.pressedMouseButtons == 0
    }
    func left() { if hoveredButton != nil || hoveredTitle != nil { hoveredButton = nil; hoveredTitle = nil; changed() } }

    func pressed(at p: CGPoint) -> Bool {
        guard p.y < height, !isOver || button(at: p) != nil else { return false }
        guard window.isEnabled, var index = titles.firstIndex(where: { $0.rect.contains(p) }) else { return true }
        // Once this event is over: a menu has a loop of its own.
        Task { @MainActor in
            while true {
                hoveredTitle = index
                changed()
                let frame = sd_window_frame(window.sd), title = titles[index]
                guard let menu = title.item.submenu else { return }
                let session = MenuSession(menu: menu, owner: window)
                var next: Int?
                session.movedOutside = { [self] mouse in
                    let s = window.backingScaleFactor, place = CGPoint(x: mouse.x / s - frame.x, y: mouse.y / s - frame.y)
                    next = titles.firstIndex { $0.rect.contains(place) }
                    return next != nil && next != index
                }
                _ = session.run(at: CGPoint(x: frame.x + title.rect.minX, y: frame.y + title.rect.maxY + 2), over: nil, width: 0)
                guard let following = next, following != index else { break }
                index = following
            }
            left()
        }
        return true
    }

    func draw(in context: CGContext, width: CGFloat) {
        let isKey = window.isKeyWindow || NSApp.keyWindow?.sheetParent === window || MenuSession.current != nil
        NSGraphicsContext.with(context, flipped: true) {
            var x: CGFloat = 12
            titles = []
            let font = NSFont.systemFont(ofSize: 12)
            if showsMenus {
                NSApp.applicationIconImage?.show(in: CGRect(x: x, y: height / 2 - 9, width: 18, height: 18), color: .labelColor)
                x += 26
                for (index, item) in (NSApp.mainMenu?.items ?? []).enumerated() where item.submenu != nil {
                    let size = item.title.size(withAttributes: [.font: font]), rect = CGRect(x: x, y: 4, width: size.width + 16, height: height - 8)
                    if hoveredTitle == titles.count { NSColor.quaternaryLabelColor.setFill(); NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill() }
                    item.title.draw(at: CGPoint(x: x + 8, y: height / 2 - size.height / 2), withAttributes: [.font: font, .foregroundColor: isKey ? NSColor.labelColor : .tertiaryLabelColor])
                    titles.append((rect, item))
                    x = rect.maxX
                    _ = index
                }
            } else if showsTitle, !window.title.isEmpty {
                let size = window.title.size(withAttributes: [.font: font])
                window.title.draw(at: CGPoint(x: x, y: height / 2 - size.height / 2), withAttributes: [.font: font, .foregroundColor: isKey ? NSColor.secondaryLabelColor : .tertiaryLabelColor])
            }
            for (place, index) in buttons.enumerated() {
                let rect = CGRect(x: width - CGFloat(place + 1) * Self.buttonWidth, y: 0, width: Self.buttonWidth, height: height), isHovered = hoveredButton == index
                if isHovered { (index == 0 ? NSColor(red: 0.77, green: 0.17, blue: 0.11, alpha: 1) : .quaternaryLabelColor).setFill(); rect.fill() }
                (isHovered && index == 0 ? NSColor.white : isKey ? .labelColor : .tertiaryLabelColor).setStroke()
                let c = CGPoint(x: rect.midX, y: rect.midY), path = NSBezierPath()
                switch index {
                case 0: path.move(to: CGPoint(x: c.x - 5, y: c.y - 5)); path.line(to: CGPoint(x: c.x + 5, y: c.y + 5)); path.move(to: CGPoint(x: c.x + 5, y: c.y - 5)); path.line(to: CGPoint(x: c.x - 5, y: c.y + 5))
                case 1:
                    if sd_window_is_maximized(window.sd) {
                        path.appendRect(CGRect(x: c.x - 4.5, y: c.y - 2.5, width: 7, height: 7))
                        path.move(to: CGPoint(x: c.x - 2.5, y: c.y - 2.5)); path.line(to: CGPoint(x: c.x - 2.5, y: c.y - 4.5)); path.line(to: CGPoint(x: c.x + 4.5, y: c.y - 4.5)); path.line(to: CGPoint(x: c.x + 4.5, y: c.y + 2.5)); path.line(to: CGPoint(x: c.x + 2.5, y: c.y + 2.5))
                    } else { path.appendRect(CGRect(x: c.x - 4.5, y: c.y - 4.5, width: 9, height: 9)) }
                default: path.move(to: CGPoint(x: c.x - 5, y: c.y + 0.5)); path.line(to: CGPoint(x: c.x + 5, y: c.y + 0.5))
                }
                path.lineWidth = 1
                path.stroke()
            }
        }
    }
}

/// What a control does, once the mouse has stayed on it.
@MainActor enum Tooltip {
    private static var window: NSWindow?
    private static var shown: String?
    private static var waiting: Task<Void, Never>?
    private static var isRecent = false

    static func hide() {
        waiting?.cancel(); waiting = nil; shown = nil
        if let window { window.orderOut(nil); window.destroy(); self.window = nil }
    }
    /// Not again until the mouse goes to something else: it was clicked, or a key pressed.
    static func silence() { let former = shown; hide(); shown = former }
    static func follow(_ view: NSView?, at root: CGPoint, in owner: NSWindow) {
        var found: String?
        for view in sequence(first: view, next: { $0?.superview }) { if let view, let tip = view.tooltip(at: view.fromRoot(root)) { found = tip.text; break } }
        guard found != shown else { return }
        let follows = window != nil
        hide()
        shown = found
        guard let found else { return }
        waiting = Task {
            try? await Task.sleep(for: .milliseconds(follows ? 100 : 700))
            guard !Task.isCancelled, NSApp.isActive, MenuSession.current == nil, NSEvent.pressedMouseButtons == 0, owner.sd != nil else { return }
            show(KeyNames.translated(found), over: owner)
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled { let text = shown; hide(); shown = text }
        }
    }
    private static func show(_ text: String, over owner: NSWindow) {
        let layout = TextCache.layout(text, font: NSFont.systemFont(ofSize: 11).sd, width: 340)
        let size = CGSize(width: layout.size.width.rounded(.up) + 16, height: layout.size.height.rounded(.up) + 10)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, kind: .menu, owner: owner)
        window.appearance = owner.effectiveAppearance
        window.backgroundColor = NSColor(name: nil) { $0.isDark ? NSColor(white: 0.2, alpha: 1) : NSColor(white: 0.97, alpha: 1) }
        let view = TooltipView(frame: NSRect(origin: .zero, size: size))
        view.text = text
        window.contentView = view
        let s = owner.backingScaleFactor, mouse = CGPoint(sd_mouse_location()), screen = CGRect(sd_screen_frame(owner.sd))
        var place = CGPoint(x: mouse.x / s + 2, y: mouse.y / s + 20)
        if place.x + size.width > screen.maxX { place.x = screen.maxX - size.width - 4 }
        if place.y + size.height > screen.maxY { place.y = mouse.y / s - size.height - 6 }
        sd_window_set_frame(window.sd, SDRect(x: place.x, y: place.y, width: size.width, height: size.height))
        window.orderFront(nil)
        self.window = window
    }
}

private final class TooltipView: NSView {
    var text = ""
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { text.draw(in: bounds.insetBy(dx: 8, dy: 5), withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor]) }
}
