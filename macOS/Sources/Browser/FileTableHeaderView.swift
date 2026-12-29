import AppKit

/// The header of the file list, with two buttons in squares at the right end of what is seen of it, that of the columns and that of the panel: over
/// `FileTable.panelColumn`, or over the other columns when they don't all fit, whatever the width of the list and wherever it's scrolled.
final class FileTableHeaderView: NSTableHeaderView {
    private let columnsButton = NSButton(), panelButton = NSButton()
    var chooseColumns: () -> Void = {}
    var togglePanel: () -> Void = {}
    /// Both squares.
    private var buttonsFrame = NSRect.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        for (button, symbol, title, action) in [(columnsButton, "slider.horizontal.3", "Columns", #selector(columnsClicked)), (panelButton, "sidebar.right", "Panel", #selector(panelClicked))] {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?.withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.target = self
            button.action = action
            addSubview(button)
        }
        columnsButton.contentTintColor = .secondaryLabelColor
        columnsButton.toolTip = "Choose the columns of the list, or one of their presets"
        columnsButton.setAccessibilityLabel("Columns")
        show(isOn: false, accentColor: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var columnsButtonFrame: NSRect { columnsButton.frame }

    /// The panel's button is lit while it's shown.
    func show(isOn: Bool, accentColor: NSColor?) {
        panelButton.contentTintColor = isOn ? accentColor ?? .controlAccentColor : .secondaryLabelColor
        panelButton.toolTip = isOn ? "Hide the panel" : "Show the panel: the metadata of the sound, and the libraries"
        panelButton.setAccessibilityLabel(isOn ? "Hide Panel" : "Show Panel")
    }

    /// Over the panel's column, or as far right as the list is seen.
    func placeButtons() {
        guard let tableView else { return }
        let index = tableView.column(withIdentifier: FileTable.panelColumn)
        columnsButton.isHidden = index < 0
        panelButton.isHidden = index < 0
        guard index >= 0 else { return }
        var rect = headerRect(ofColumn: index)
        let right = superview?.bounds.maxX ?? bounds.maxX
        rect.origin.x = min(rect.minX, right - rect.width)
        guard buttonsFrame != rect else { return }
        buttonsFrame = rect
        (columnsButton.frame, panelButton.frame) = rect.divided(atDistance: rect.width / 2, from: .minXEdge)
        needsDisplay = true
    }

    /// Under the buttons, the end of the header, where their column is, in place of the titles that are there.
    override func draw(_ dirtyRect: NSRect) {
        let index = tableView?.column(withIdentifier: FileTable.panelColumn) ?? -1, buttons = buttonsFrame
        let end = index < 0 ? buttons : headerRect(ofColumn: index)
        guard end.minX > buttons.minX + 0.5, let context = NSGraphicsContext.current?.cgContext else { return super.draw(dirtyRect) }
        context.saveGState()
        context.clip(to: NSRect(x: bounds.minX, y: bounds.minY, width: buttons.minX - bounds.minX, height: bounds.height))
        super.draw(dirtyRect)
        context.restoreGState()
        context.saveGState()
        context.clip(to: buttons)
        context.translateBy(x: buttons.minX - end.minX, y: 0)
        super.draw(end)
        context.restoreGState()
    }

    /// Scrolled sideways, or made wider or narrower: the buttons stay at the right end.
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
            NotificationCenter.default.removeObserver(self, name: name, object: nil)
            if let superview { NotificationCenter.default.addObserver(self, selector: #selector(seenPartChanged), name: name, object: superview) }
        }
        superview?.postsBoundsChangedNotifications = true
        superview?.postsFrameChangedNotifications = true
        placeButtons()
    }

    @objc private func seenPartChanged() { placeButtons() }

    override func layout() {
        super.layout()
        placeButtons()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        placeButtons()
    }

    @objc private func columnsClicked() { chooseColumns() }

    @objc private func panelClicked() { togglePanel() }
}
