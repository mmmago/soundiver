import AppKit

/// Where a tab had scrolled the file list: the sound at the top, and how far up it was. Put back on that sound
/// when it's still there (sounds may have been added above it), or else at the same height.
struct ListScrollPosition: Equatable {
    var topID: Int64?
    /// From the top of that row to the top of what is shown.
    var offset: CGFloat = 0
    var y: CGFloat = 0
    /// The first row right under the header, whatever its height.
    private var isTop = false

    static let top = ListScrollPosition(isTop: true)

    @MainActor init?(of table: NSTableView, results: [Int64]) {
        guard let clipView = table.enclosingScrollView?.contentView else { return nil }
        y = clipView.bounds.minY
        let row = table.row(at: NSPoint(x: 0, y: max(0, y)))
        guard row >= 0, row < results.count else { return }
        topID = results[row]
        offset = y - table.rect(ofRow: row).minY
    }

    private init(isTop: Bool) { self.isTop = isTop }

    @MainActor func apply(to table: NSTableView, results: [Int64]) {
        guard let clipView = table.enclosingScrollView?.contentView else { return }
        var bounds = clipView.bounds
        if isTop {
            // The list starts under the header, which the clip view goes under: 0 would hide the first row.
            bounds.origin.y = -clipView.contentInsets.top
        } else if let topID, let row = results.firstIndex(of: topID) {
            bounds.origin.y = table.rect(ofRow: row).minY + offset
        } else {
            bounds.origin.y = y
        }
        clipView.scroll(to: clipView.constrainBoundsRect(bounds).origin)
        table.enclosingScrollView?.reflectScrolledClipView(clipView)
    }
}
