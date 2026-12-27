import AppKit

/// Only there for what is dragged: the clicks go to what is under it. SwiftUI's `dropDestination` isn't enough over a `List`, which takes the drags itself
/// and refuses them.
final class FolderDropNSView: NSView {
    var take: ([URL]) -> Bool = { _ in false }
    var color = NSColor.controlAccentColor
    private var isTarget = false { didSet { if isTarget != oldValue { needsDisplay = true } } }

    init() {
        super.init(frame: .zero)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard isTarget else { return }
        color.setStroke()
        let frame = NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 4), xRadius: 8, yRadius: 8)
        frame.lineWidth = 2
        frame.stroke()
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        isTarget = !Indexer.folders(among: Self.urls(sender)).isEmpty
        return operation
    }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { operation }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { isTarget = false }
    override func draggingEnded(_ sender: any NSDraggingInfo) { isTarget = false }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        isTarget = false
        return take(Self.urls(sender))
    }

    private var operation: NSDragOperation { isTarget ? .copy : [] }

    private static func urls(_ sender: any NSDraggingInfo) -> [URL] {
        sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }
}
