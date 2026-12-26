import AppKit

/// The dot in front of a file. Clicking it doesn't select the file, and so doesn't play it.
final class MarkCell: NSTableCellView {
    private let button = NSButton()
    private var clicked: () -> Void = {}

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.refusesFirstResponder = true
        button.target = self
        button.action = #selector(click)
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: leadingAnchor), button.trailingAnchor.constraint(equalTo: trailingAnchor),
            button.topAnchor.constraint(equalTo: topAnchor), button.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(isMarked: Bool, clicked: @escaping () -> Void) {
        self.clicked = clicked
        button.image = NSImage(systemSymbolName: isMarked ? "circle.fill" : "circle", accessibilityDescription: isMarked ? "Marked" : "Not marked")?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .regular))
        button.contentTintColor = isMarked ? .systemOrange : .tertiaryLabelColor
        button.toolTip = isMarked ? "Remove the mark" : "Mark"
    }

    @objc private func click() { clicked() }
}
