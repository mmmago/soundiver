import AppKit

/// Text of the list that can be written in after a double-click: a name or a description.
final class EditableCell: NSTableCellView, NSTextFieldDelegate {
    private let label = NSTextField(labelWithString: "")
    private let restingColor: NSColor
    private let restingLineBreak: NSLineBreakMode
    /// Gets the new text, or nil when it stays as it was.
    private var ended: ((String?) -> Void)?

    var isEditing: Bool { ended != nil }

    init(identifier: NSUserInterfaceItemIdentifier, color: NSColor = .secondaryLabelColor, lineBreak: NSLineBreakMode = .byTruncatingTail) {
        restingColor = color
        restingLineBreak = lineBreak
        super.init(frame: .zero)
        self.identifier = identifier
        label.font = .systemFont(ofSize: 12)
        label.usesSingleLineMode = true
        label.delegate = self
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        setEditable(false)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ text: String, toolTip: String?) {
        label.stringValue = text
        self.toolTip = toolTip
    }

    /// `selecting` is the part of the text selected at first, all of it when nil.
    func edit(selecting selection: NSRange? = nil, ended: @escaping (String?) -> Void) {
        self.ended = ended
        setEditable(true)
        window?.makeFirstResponder(label)
        if let selection, let editor = label.currentEditor() { editor.selectedRange = selection }
    }

    private func setEditable(_ isEditable: Bool) {
        label.isEditable = isEditable
        label.drawsBackground = isEditable
        label.backgroundColor = .textBackgroundColor
        label.textColor = isEditable ? .labelColor : restingColor
        label.lineBreakMode = isEditable ? .byClipping : restingLineBreak
        label.cell?.isScrollable = isEditable
    }

    private func end(_ text: String?) {
        guard let ended else { return }
        self.ended = nil
        setEditable(false)
        ended(text)
    }

    func controlTextDidEndEditing(_ notification: Notification) { end(label.stringValue) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline), #selector(NSResponder.insertTab), #selector(NSResponder.insertBacktab):
            end(textView.string)
        case #selector(NSResponder.cancelOperation):
            end(nil)
        default:
            return false
        }
        // The arrow keys and the single-key commands work again.
        var view = superview
        while let current = view, !(current is NSTableView) { view = current.superview }
        window?.makeFirstResponder(view)
        return true
    }
}
