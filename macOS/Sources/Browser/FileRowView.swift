import AppKit

/// Row view for `FileTable` that applies a custom accent color to the emphasized selection highlight.
final class FileRowView: NSTableRowView {
    var accentColor: RGBColor? { didSet { if accentColor != oldValue { needsDisplay = true } } }

    override func drawSelection(in dirtyRect: NSRect) {
        guard let accentColor else {
            super.drawSelection(in: dirtyRect)
            return
        }
        guard selectionHighlightStyle != .none else { return }
        (isEmphasized ? accentColor.nsColor : NSColor.unemphasizedSelectedContentBackgroundColor).setFill()
        dirtyRect.fill()
    }
}
