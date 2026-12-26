import AppKit

/// The header of the file list, with the panel's button in a square at its right end, over `FileTable.panelColumn`: it stays
/// right of the last column, and scrolls with them.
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

    /// Over the panel's column, wherever it is now.
    func placeButton() {
        guard let tableView else { return }
        let index = tableView.column(withIdentifier: FileTable.panelColumn)
        panelButton.isHidden = index < 0
        guard index >= 0 else { return }
        let rect = headerRect(ofColumn: index)
        if panelButton.frame != rect { panelButton.frame = rect }
    }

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
