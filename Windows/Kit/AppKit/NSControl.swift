import Foundation
import SDPlatform

@MainActor open class NSControl: NSView {
    public struct StateValue: RawRepresentable, Hashable, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
        public static let off = Self(rawValue: 0), on = Self(rawValue: 1), mixed = Self(rawValue: -1)
    }
    public enum ControlSize: UInt, Sendable { case regular, small, mini, large }
    public weak var target: AnyObject?
    public var action: Selector?
    open var isEnabled = true { didSet { if isEnabled != oldValue { needsDisplay = true } } }
    open var doubleValue: Double = 0
    open var stringValue = ""
    open var objectValue: Any?
    public var integerValue: Int { get { Int(doubleValue) } set { doubleValue = Double(newValue) } }
    public var floatValue: Float { get { Float(doubleValue) } set { doubleValue = Double(newValue) } }
    public var isContinuous = true, refusesFirstResponder = false
    public var isHighlighted = false { didSet { needsDisplay = true } }
    public var controlSize = ControlSize.regular { didSet { needsDisplay = true } }
    public var font: NSFont? = .systemFont(ofSize: 13) { didSet { needsDisplay = true; invalidateIntrinsicContentSize() } }
    public var alignment = NSTextAlignment.natural { didSet { needsDisplay = true } }
    public var lineBreakMode = NSLineBreakMode.byClipping { didSet { needsDisplay = true } }
    public var usesSingleLineMode = false
    @discardableResult open func sendAction(_ action: Selector?, to target: Any?) -> Bool { action?.call(target as AnyObject?, self); return action != nil }
    public func sizeToFit() { setFrameSize(fittingSize) }
    open override func mouseDown(with event: NSEvent) {}
}

@MainActor public protocol NSControlTextEditingDelegate: AnyObject {
    func controlTextDidBeginEditing(_ notification: Notification)
    func controlTextDidChange(_ notification: Notification)
    func controlTextDidEndEditing(_ notification: Notification)
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool
}
extension NSControlTextEditingDelegate {
    public func controlTextDidBeginEditing(_ notification: Notification) {}
    public func controlTextDidChange(_ notification: Notification) {}
    public func controlTextDidEndEditing(_ notification: Notification) {}
    public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool { false }
}
public protocol NSTextFieldDelegate: NSControlTextEditingDelegate {}

@MainActor open class NSTextField: NSControl {
    @MainActor public final class Cell { public var isScrollable = false, wraps = false }
    public let cell: Cell? = Cell()
    public weak var delegate: (any NSTextFieldDelegate)?
    public var isEditable = true, isSelectable = true
    public var isBordered = false { didSet { needsDisplay = true } }
    public var isBezeled = true { didSet { needsDisplay = true } }
    public var drawsBackground = false { didSet { needsDisplay = true } }
    public var backgroundColor: NSColor? { didSet { needsDisplay = true } }
    public var textColor: NSColor? = .labelColor { didSet { needsDisplay = true } }
    public var placeholderString: String? { didSet { needsDisplay = true } }
    public var maximumNumberOfLines = 1
    /// Around the text, for the fields of SwiftUI.
    var inset = CGSize(width: 2, height: 0) { didSet { needsDisplay = true } }
    var isRounded = false, placeholderColor = NSColor.placeholderTextColor
    var changed: (String) -> Void = { _ in }, submitted: () -> Void = {}, focused: (Bool) -> Void = { _ in }, cancelled: (() -> Bool)?
    private var editor: NSTextView?

    public override init(frame: NSRect) { super.init(frame: frame) }
    public convenience init(labelWithString text: String) { self.init(frame: .zero); stringValue = text; isEditable = false; isSelectable = false; isBezeled = false }
    public convenience init(string: String) { self.init(frame: .zero); stringValue = string }
    public required init?(coder: NSCoder) { fatalError() }

    open override var stringValue: String { didSet { if stringValue != oldValue { needsDisplay = true; if let editor, editor.string != stringValue { editor.string = stringValue } } } }
    public func currentEditor() -> NSText? { editor }
    public func selectText(_ sender: Any?) { window?.makeFirstResponder(self); editor?.selectAll(nil) }
    open override var acceptsFirstResponder: Bool { isEditable && isEnabled && !refusesFirstResponder }
    open override var intrinsicContentSize: NSSize {
        let size = (stringValue.isEmpty ? placeholderString ?? " " : stringValue).size(withAttributes: [.font: font ?? .systemFont(ofSize: 13)])
        return NSSize(width: size.width.rounded(.up) + inset.width * 2, height: size.height.rounded(.up) + inset.height * 2)
    }
    private var textRect: CGRect {
        let height = (font ?? .systemFont(ofSize: 13)).lineHeight
        return CGRect(x: inset.width, y: (bounds.height - height) / 2, width: max(0, bounds.width - 2 * inset.width), height: height)
    }

    open override func becomeFirstResponder() -> Bool {
        guard acceptsFirstResponder, let window else { return false }
        let editor = NSTextView(field: self)
        self.editor = editor
        editor.frame = textRect
        addSubview(editor)
        editor.string = stringValue
        editor.selectAll(nil)
        window.makeFirstResponder(editor)
        focused(true)
        delegate?.controlTextDidBeginEditing(Notification(name: Notification.Name("NSControlTextDidBeginEditing"), object: self))
        needsDisplay = true
        return true
    }
    func editorChanged(_ text: String) { stringValue = text; changed(text); delegate?.controlTextDidChange(Notification(name: Notification.Name("NSControlTextDidChange"), object: self)) }
    func editorEnded() {
        guard let editor else { return }
        self.editor = nil
        stringValue = editor.string
        editor.field = nil
        editor.removeFromSuperview()
        needsDisplay = true
        focused(false)
        delegate?.controlTextDidEndEditing(Notification(name: Notification.Name("NSControlTextDidEndEditing"), object: self))
    }
    /// Whether the command was taken care of.
    func command(_ selector: Selector) -> Bool {
        if let editor, delegate?.control(self, textView: editor, doCommandBy: selector) == true { return true }
        if selector == .insertNewline { submitted(); if let action { sendAction(action, to: target) }; return true }
        if selector == .cancelOperation { return cancelled?() ?? false }
        return false
    }

    open override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); editor?.frame = textRect }
    open override var isFlipped: Bool { true }
    open override func hitTest(_ point: NSPoint) -> NSView? { !isEditable && !isSelectable ? nil : super.hitTest(point) }
    open override func mouseDown(with event: NSEvent) { if isEditable, isEnabled { if editor == nil { window?.makeFirstResponder(self) }; editor?.mouseDown(with: event) } else { super.mouseDown(with: event) } }
    open override func mouseDragged(with event: NSEvent) { editor?.mouseDragged(with: event) }
    open override func mouseUp(with event: NSEvent) { editor?.mouseUp(with: event) }
    open override func resetCursorRects() { if isEditable, isEnabled { addCursorRect(bounds, cursor: .iBeam) } }

    open override func draw(_ dirtyRect: NSRect) {
        if isRounded {
            let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
            NSColor(name: nil) { $0.isDark ? NSColor(white: 1, alpha: 0.07) : .white }.setFill(); shape.fill()
            shape.lineWidth = editor == nil ? 1 : 2
            (editor == nil ? NSColor.separatorColor : .controlAccentColor.withAlphaComponent(0.8)).setStroke(); shape.stroke()
        } else if drawsBackground { (backgroundColor ?? .textBackgroundColor).setFill(); bounds.fill() }
        guard editor == nil else { return }
        let font = font ?? .systemFont(ofSize: 13)
        let isPlaceholder = stringValue.isEmpty, text = isPlaceholder ? placeholderString ?? "" : stringValue
        guard !text.isEmpty else { return }
        var color = isPlaceholder ? placeholderColor : textColor ?? .labelColor
        if (superview as? NSTableCellView)?.backgroundStyle == .emphasized { color = .alternateSelectedControlTextColor }
        if !isEnabled { color = .disabledControlTextColor }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = lineBreakMode; style.alignment = alignment
        let rect = maximumNumberOfLines == 1 ? textRect : bounds
        NSGraphicsContext.current?.cgContext.clip(to: rect.insetBy(dx: 0, dy: -2))
        text.draw(in: rect, withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }
}

@MainActor open class NSText: NSView {
    open var string = ""
    /// In UTF-16, as `NSString`'s.
    open var selectedRange = NSRange(location: 0, length: 0)
}

/// One line of text being written.
@MainActor open class NSTextView: NSText {
    weak var field: NSTextField?
    private var anchor = 0
    private var scrolled: CGFloat = 0
    private var blink: Task<Void, Never>?
    private var isCaretShown = true
    private var undoStates: [(String, NSRange)] = [], redoStates: [(String, NSRange)] = []
    private var isTypingRun = false
    private var wordStart: NSRange?

    init(field: NSTextField) { self.field = field; super.init(frame: .zero) }
    public override init(frame: NSRect) { super.init(frame: frame) }
    public required init?(coder: NSCoder) { fatalError() }
    open override var isFlipped: Bool { true }
    open override var clipsToBounds: Bool { get { true } set {} }
    open override var acceptsFirstResponder: Bool { true }
    public func hasMarkedText() -> Bool { false }
    open override var string: String { didSet { let end = (string as NSString).length; if NSMaxRange(selectedRange) > end { selectedRange = NSRange(location: end, length: 0) }; needsDisplay = true } }
    open override var selectedRange: NSRange { didSet { isCaretShown = true; reveal(); needsDisplay = true } }

    private var layout: TextLayout { TextCache.layout(string, font: (field?.font ?? .systemFont(ofSize: 13)).sd) }
    private func x(_ index: Int) -> CGFloat { CGFloat(sd_text_caret(layout.sd, Int32(index)).x) }
    private func index(at point: CGPoint) -> Int { Int(sd_text_index(layout.sd, Double(point.x + scrolled), 2)) }
    private var caret: Int { anchor == selectedRange.location ? NSMaxRange(selectedRange) : selectedRange.location }
    private func reveal() {
        guard bounds.width > 4 else { return }
        let place = x(caret)
        if place - scrolled > bounds.width - 2 { scrolled = place - bounds.width + 2 }
        if place - scrolled < 0 { scrolled = place }
        scrolled = max(0, min(scrolled, max(0, CGFloat(layout.size.width) + 2 - bounds.width)))
    }
    open override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); reveal() }

    open override func becomeFirstResponder() -> Bool {
        blink = Task { [weak self] in while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(530)); guard let self, !Task.isCancelled else { return }; isCaretShown.toggle(); needsDisplay = true } }
        return true
    }
    open override func resignFirstResponder() -> Bool { blink?.cancel(); blink = nil; field?.editorEnded(); return true }

    open override func draw(_ dirtyRect: NSRect) {
        let isKey = window?.isKeyWindow == true
        if selectedRange.length > 0 {
            (isKey ? NSColor.selectedTextBackgroundColor : .unemphasizedSelectedContentBackgroundColor).setFill()
            let from = x(selectedRange.location) - scrolled, to = x(NSMaxRange(selectedRange)) - scrolled
            CGRect(x: from, y: 0, width: to - from, height: bounds.height).fill()
        }
        let color = field?.textColor ?? .labelColor
        if string.isEmpty, let placeholder = field?.placeholderString { placeholder.draw(at: .zero, withAttributes: [.font: field?.font ?? .systemFont(ofSize: 13), .foregroundColor: field?.placeholderColor ?? .placeholderTextColor]) } else {
            sd_text_draw(NSGraphicsContext.current!.cgContext.sd, layout.sd, Double(-scrolled), 0, color.resolved())
        }
        if selectedRange.length == 0, isCaretShown, isKey { NSColor.controlAccentColor.setFill(); CGRect(x: (x(caret) - scrolled).rounded(), y: 0, width: 1.5, height: bounds.height).fill() }
        if let window { let root = toRoot(CGPoint(x: x(caret) - scrolled, y: 0)); sd_window_caret(window.sd, SDRect(x: root.x, y: root.y + window.stripHeight, width: 1, height: bounds.height)) }
    }

    // MARK: Mouse

    open override func mouseDown(with event: NSEvent) {
        let index = index(at: convert(event.locationInWindow, from: nil))
        isTypingRun = false
        wordStart = nil
        if event.clickCount >= 3 { selectAll(nil) } else if event.clickCount == 2 { let word = word(around: index); anchor = word.location; selectedRange = word; wordStart = word } else if event.modifierFlags.contains(.shift) { select(to: index) } else { anchor = index; selectedRange = NSRange(location: index, length: 0) }
    }
    open override func mouseDragged(with event: NSEvent) {
        let index = index(at: convert(event.locationInWindow, from: nil))
        if let start = wordStart { let word = word(around: index), low = min(start.location, word.location), high = max(NSMaxRange(start), NSMaxRange(word)); anchor = word.location < start.location ? high : low; selectedRange = NSRange(location: low, length: high - low) } else { select(to: index) }
    }
    open override func mouseUp(with event: NSEvent) {}
    open override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        func add(_ title: String, _ key: String, _ isOn: Bool, _ body: @escaping () -> Void) { let item = NSMenuItem(title: title, action: nil, keyEquivalent: key); item.handler = body; item.isEnabled = isOn; menu.addItem(item) }
        add("Cut", "x", selectedRange.length > 0) { self.cut(nil) }
        add("Copy", "c", selectedRange.length > 0) { self.copy(nil) }
        add("Paste", "v", true) { self.paste(nil) }
        menu.addItem(.separator())
        add("Select All", "a", !string.isEmpty) { self.selectAll(nil) }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
    open override func resetCursorRects() { addCursorRect(bounds, cursor: .iBeam) }

    // MARK: Editing

    private func select(to index: Int) { selectedRange = NSRange(location: min(anchor, index), length: abs(index - anchor)) }
    public func selectAll(_ sender: Any?) { anchor = 0; selectedRange = NSRange(location: 0, length: (string as NSString).length) }
    public func copy(_ sender: Any?) { if selectedRange.length > 0 { NSPasteboard.general.setString((string as NSString).substring(with: selectedRange), forType: .string) } }
    public func cut(_ sender: Any?) { copy(nil); if selectedRange.length > 0 { insertText("") } }
    public func paste(_ sender: Any?) { if let text = NSPasteboard.general.string(forType: .string) { isTypingRun = false; insertText(text.split(whereSeparator: \.isNewline).joined(separator: " ")) } }
    public func insertText(_ text: Any) { replace(selectedRange, with: text as? String ?? "") }
    private func replace(_ range: NSRange, with text: String, isTyping: Bool = false) {
        if !(isTyping && isTypingRun) { undoStates.append((string, selectedRange)); redoStates = [] }
        isTypingRun = isTyping
        string = (string as NSString).replacingCharacters(in: range, with: text)
        anchor = range.location + (text as NSString).length
        selectedRange = NSRange(location: anchor, length: 0)
        field?.editorChanged(string)
    }
    private func restore(_ from: inout [(String, NSRange)], _ to: inout [(String, NSRange)]) {
        guard let last = from.popLast() else { return }
        to.append((string, selectedRange))
        string = last.0; selectedRange = last.1; anchor = last.1.location; isTypingRun = false
        field?.editorChanged(string)
    }
    private func word(around index: Int) -> NSRange {
        let text = string as NSString
        guard text.length > 0 else { return NSRange(location: 0, length: 0) }
        func isWord(_ i: Int) -> Bool { UnicodeScalar(text.character(at: i)).map { CharacterSet.alphanumerics.contains($0) } ?? true }
        let at = min(index, text.length - 1), kind = isWord(at)
        var low = at, high = at + 1
        while low > 0, isWord(low - 1) == kind { low -= 1 }
        while high < text.length, isWord(high) == kind { high += 1 }
        return NSRange(location: low, length: high - low)
    }
    private func step(_ from: Int, forward: Bool, byWord: Bool) -> Int {
        let text = string as NSString
        if forward ? from >= text.length : from <= 0 { return from }
        if !byWord { let range = text.rangeOfComposedCharacterSequence(at: forward ? from : from - 1); return forward ? NSMaxRange(range) : range.location }
        func isWord(_ i: Int) -> Bool { UnicodeScalar(text.character(at: i)).map { CharacterSet.alphanumerics.contains($0) } ?? true }
        var i = from
        if forward { while i < text.length, isWord(i) { i += 1 }; while i < text.length, !isWord(i) { i += 1 } } else { while i > 0, !isWord(i - 1) { i -= 1 }; while i > 0, isWord(i - 1) { i -= 1 } }
        return i
    }
    private func move(to index: Int, extending: Bool) { isTypingRun = false; if extending { select(to: index) } else { anchor = index; selectedRange = NSRange(location: index, length: 0) } }

    open override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .option, .control]) == .command else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "a": selectAll(nil); case "c": copy(nil); case "x": cut(nil); case "v": paste(nil)
        case "z": if event.modifierFlags.contains(.shift) { restore(&redoStates, &undoStates) } else { restore(&undoStates, &redoStates) }
        case "y": restore(&redoStates, &undoStates)
        default: return false
        }
        return true
    }
    open override func keyDown(with event: NSEvent) {
        let extends = event.modifierFlags.contains(.shift), byWord = event.modifierFlags.contains(.command), end = (string as NSString).length
        switch event.specialKey {
        case .leftArrow?: move(to: !extends && selectedRange.length > 0 && !byWord ? selectedRange.location : step(caret, forward: false, byWord: byWord), extending: extends)
        case .rightArrow?: move(to: !extends && selectedRange.length > 0 && !byWord ? NSMaxRange(selectedRange) : step(caret, forward: true, byWord: byWord), extending: extends)
        case .home?: move(to: 0, extending: extends)
        case .end?: move(to: end, extending: extends)
        case .upArrow?: if field?.command(.moveUp) != true { move(to: 0, extending: extends) }
        case .downArrow?: if field?.command(.moveDown) != true { move(to: end, extending: extends) }
        case .delete?, .backspace?:
            if field?.command(.deleteBackward) == true { return }
            if selectedRange.length > 0 { replace(selectedRange, with: "") } else { let from = step(caret, forward: false, byWord: byWord); if from != caret { replace(NSRange(location: from, length: caret - from), with: "", isTyping: true) } }
        case .deleteForward?: if selectedRange.length > 0 { replace(selectedRange, with: "") } else { let to = step(caret, forward: true, byWord: byWord); if to != caret { replace(NSRange(location: caret, length: to - caret), with: "") } }
        case .carriageReturn?, .enter?: _ = field?.command(.insertNewline)
        case .tab?, .backTab?: if field?.command(extends ? .insertBacktab : .insertTab) != true { window?.selectNextKeyView(backwards: extends) }
        default:
            if event.keyCode == 0x35 { if field?.command(.cancelOperation) != true { super.cancelOperation(nil) }; return }
            if !event.typed.isEmpty { replace(selectedRange, with: event.typed, isTyping: selectedRange.length == 0) }
        }
    }
}

@MainActor open class NSButton: NSControl {
    public enum ImagePosition: UInt, Sendable { case noImage, imageOnly, imageLeft, imageRight }
    public var title = "" { didSet { needsDisplay = true } }
    public var image: NSImage? { didSet { needsDisplay = true } }
    public var isBordered = true, imagePosition = ImagePosition.noImage
    public var contentTintColor: NSColor? { didSet { needsDisplay = true } }
    public var state = StateValue.off { didSet { needsDisplay = true } }
    private var isPressed = false { didSet { if isPressed != oldValue { needsDisplay = true } } }
    open override var isFlipped: Bool { true }
    open override var intrinsicContentSize: NSSize { image?.size ?? title.size(withAttributes: [.font: font ?? .systemFont(ofSize: 13)]) }
    open override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    open override func mouseDown(with event: NSEvent) { if isEnabled { isPressed = true } }
    open override func mouseDragged(with event: NSEvent) { if isEnabled { isPressed = bounds.contains(convert(event.locationInWindow, from: nil)) } }
    open override func mouseUp(with event: NSEvent) { if isPressed { isPressed = false; performClick(nil) } }
    public func performClick(_ sender: Any?) { sendAction(action, to: target) }
    open override func draw(_ dirtyRect: NSRect) {
        let color = (contentTintColor ?? .labelColor).withAlphaComponent((contentTintColor ?? .labelColor).alphaComponent * (isPressed ? 0.6 : 1))
        if let image { image.show(in: CGRect(x: bounds.midX - image.size.width / 2, y: bounds.midY - image.size.height / 2, width: image.size.width, height: image.size.height), color: color) } else {
            let size = title.size(withAttributes: [.font: font ?? .systemFont(ofSize: 13)])
            title.draw(at: CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2), withAttributes: [.font: font ?? .systemFont(ofSize: 13), .foregroundColor: color])
        }
    }
}

@MainActor public final class NSSegmentedControl: NSControl {
    public enum SwitchTracking: UInt, Sendable { case selectOne, selectAny, momentary }
    public enum Distribution: Int, Sendable { case fit, fill, fillEqually, fillProportionally }
    private var labels: [String] = []
    public var segmentDistribution = Distribution.fit
    public var selectedSegment = -1 { didSet { if selectedSegment != oldValue { needsDisplay = true } } }
    public var selectedSegmentBezelColor: NSColor? { didSet { needsDisplay = true } }
    public var segmentCount: Int { get { labels.count } set { while labels.count > newValue { labels.removeLast() }; while labels.count < newValue { labels.append("") }; needsDisplay = true } }
    /// They're all like the control.
    public func isEnabled(forSegment index: Int) -> Bool { isEnabled }
    public func label(forSegment index: Int) -> String? { labels.indices.contains(index) ? labels[index] : nil }
    public func setLabel(_ label: String, forSegment index: Int) { labels[index] = label; needsDisplay = true }
    public convenience init(labels: [String], trackingMode: SwitchTracking, target: Any?, action: Selector?) { self.init(frame: .zero); self.labels = labels; self.target = target as AnyObject?; self.action = action }
    public override var isFlipped: Bool { true }
    public override var intrinsicContentSize: NSSize { NSSize(width: labels.map { $0.size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width + 20 }.reduce(0, +), height: 24) }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    public override func mouseDown(with event: NSEvent) {
        let index = Int(convert(event.locationInWindow, from: nil).x / max(1, bounds.width) * CGFloat(labels.count))
        guard isEnabled, labels.indices.contains(index), index != selectedSegment else { return }
        selectedSegment = index
        sendAction(action, to: target)
    }
    public override func draw(_ dirtyRect: NSRect) { Segments.draw(labels, selected: selectedSegment, in: CGRect(x: 0, y: bounds.midY - 12, width: bounds.width, height: 24), color: selectedSegmentBezelColor ?? .controlAccentColor, isEnabled: isEnabled) }
}

@MainActor enum Segments {
    static func draw(_ labels: [String], selected: Int, in area: CGRect, color: NSColor, isEnabled: Bool) {
        NSColor.controlColor.withAlphaComponent(0.09).setFill()
        NSBezierPath(roundedRect: area, xRadius: 6, yRadius: 6).fill()
        let width = area.width / CGFloat(max(1, labels.count)), font = NSFont.systemFont(ofSize: 12)
        for (i, label) in labels.enumerated() {
            let rect = CGRect(x: area.minX + CGFloat(i) * width, y: area.minY, width: width, height: area.height)
            if i == selected { color.setFill(); NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5).fill() } else if i > 0, i != selected + 1 { NSColor.separatorColor.setFill(); CGRect(x: rect.minX, y: rect.minY + 6, width: 1, height: rect.height - 12).fill() }
            let style = NSMutableParagraphStyle(); style.lineBreakMode = .byTruncatingTail; style.alignment = .center
            label.draw(in: CGRect(x: rect.minX + 4, y: rect.midY - font.lineHeight / 2, width: rect.width - 8, height: font.lineHeight), withAttributes: [.font: font, .foregroundColor: !isEnabled ? NSColor.tertiaryLabelColor : i == selected ? .white : .labelColor, .paragraphStyle: style])
        }
    }
}
