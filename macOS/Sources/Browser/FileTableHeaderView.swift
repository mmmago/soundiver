import AppKit

/// The header of the file list, with the panel's button in a square at the right end of what is seen of it: over `FileTable.panelColumn`, or over the
/// other columns when they don't all fit, whatever the width of the list and wherever it's scrolled.
final class FileTableHeaderView: NSTableHeaderView {
    private let panelButton = NSButton()
    var togglePanel: () -> Void = {}

    override init(frame: NSRect) {
        super.init(frame: frame)
        panelButton.image = NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: "Panel")?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
        panelButton.isBordered = false
        panelButton.imagePosition = .imageOnly
        panelButton.target = self
        panelButton.action = #selector(clicked)
        addSubview(panelButton)
        show(isOn: false, accentColor: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Lit while the panel is shown.
    func show(isOn: Bool, accentColor: NSColor?) {
        panelButton.contentTintColor = isOn ? accentColor ?? .controlAccentColor : .secondaryLabelColor
        panelButton.toolTip = isOn ? "Hide the panel" : "Show the panel: the metadata of the sound, and the libraries"
        panelButton.setAccessibilityLabel(isOn ? "Hide Panel" : "Show Panel")
    }

    /// Over the panel's column, or as far right as the list is seen.
    func placeButton() {
        guard let tableView else { return }
        let index = tableView.column(withIdentifier: FileTable.panelColumn)
        panelButton.isHidden = index < 0
        guard index >= 0 else { return }
        var rect = headerRect(ofColumn: index)
        let right = superview?.bounds.maxX ?? bounds.maxX
        rect.origin.x = min(rect.minX, right - rect.width)
        guard panelButton.frame != rect else { return }
        panelButton.frame = rect
        needsDisplay = true
    }

    /// Under the button, the end of the header, where its column is, in place of the titles that are there.
    override func draw(_ dirtyRect: NSRect) {
        let index = tableView?.column(withIdentifier: FileTable.panelColumn) ?? -1, button = panelButton.frame
        let end = index < 0 ? button : headerRect(ofColumn: index)
        guard end.minX > button.minX + 0.5, let context = NSGraphicsContext.current?.cgContext else { return super.draw(dirtyRect) }
        context.saveGState()
        context.clip(to: NSRect(x: bounds.minX, y: bounds.minY, width: button.minX - bounds.minX, height: bounds.height))
        super.draw(dirtyRect)
        context.restoreGState()
        context.saveGState()
        context.clip(to: button)
        context.translateBy(x: button.minX - end.minX, y: 0)
        super.draw(end)
        context.restoreGState()
    }

    /// Scrolled sideways, or made wider or narrower: the button stays at the right end.
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
            NotificationCenter.default.removeObserver(self, name: name, object: nil)
            if let superview { NotificationCenter.default.addObserver(self, selector: #selector(seenPartChanged), name: name, object: superview) }
        }
        superview?.postsBoundsChangedNotifications = true
        superview?.postsFrameChangedNotifications = true
        placeButton()
    }

    @objc private func seenPartChanged() { placeButton() }

    override func layout() {
        super.layout()
        placeButton()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        placeButton()
    }

    @objc private func clicked() { togglePanel() }
}
