import Foundation
import SDPlatform

/// `NSSortDescriptor`, whose keys Foundation doesn't have on Windows.
public struct NSColumnSort: Equatable, Sendable {
    public let key: String?, ascending: Bool
    public init(key: String?, ascending: Bool) { self.key = key; self.ascending = ascending }
}

@MainActor open class NSTableCellView: NSView {
    public var textField: NSTextField?
    public var imageView: NSView?
    open var backgroundStyle = NSView.BackgroundStyle.normal { didSet { if backgroundStyle != oldValue { needsDisplay = true; textField?.needsDisplay = true; subviews.forEach { $0.needsDisplay = true } } } }
    open override func layout() { super.layout() }
}

@MainActor open class NSTableRowView: NSView {
    public enum HighlightStyle: Int, Sendable { case none = -1, regular = 0, sourceList = 1 }
    public var selectionHighlightStyle = HighlightStyle.regular
    public var isSelected = false { didSet { if isSelected != oldValue { styleChanged() } } }
    public var isEmphasized = false { didSet { if isEmphasized != oldValue { styleChanged() } } }
    open override var isFlipped: Bool { true }
    fileprivate var cells: [ObjectIdentifier: NSView] = [:]
    fileprivate var row = -1
    private func styleChanged() { needsDisplay = true; updateCells() }
    fileprivate func updateCells() { for case let cell as NSTableCellView in cells.values { cell.backgroundStyle = isSelected && isEmphasized ? .emphasized : .normal } }
    open func drawSelection(in dirtyRect: NSRect) { (isEmphasized ? NSColor.selectedContentBackgroundColor : .unemphasizedSelectedContentBackgroundColor).setFill(); dirtyRect.fill() }
    open func drawBackground(in dirtyRect: NSRect) {}
    open override func draw(_ dirtyRect: NSRect) { drawBackground(in: dirtyRect); if isSelected { drawSelection(in: dirtyRect) } }
}

@MainActor public final class NSTableColumn {
    public struct ResizingOptions: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }; public static let autoresizingMask = Self(rawValue: 1), userResizingMask = Self(rawValue: 2) }
    @MainActor public final class HeaderCell { public var alignment = NSTextAlignment.left }
    public let identifier: NSUserInterfaceItemIdentifier
    public var title = "", headerToolTip: String?, isHidden = false, isEditable = false
    public let headerCell = HeaderCell()
    public var width: CGFloat = 100 { didSet { width = min(max(width, minWidth), maxWidth); if width != oldValue { table?.columnResized(self) } } }
    public var minWidth: CGFloat = 10, maxWidth: CGFloat = 10000
    public var resizingMask: ResizingOptions = [.autoresizingMask, .userResizingMask]
    public var sortDescriptorPrototype: NSColumnSort?
    fileprivate(set) weak var table: NSTableView?
    public init(identifier: NSUserInterfaceItemIdentifier) { self.identifier = identifier }
}

@MainActor public protocol NSTableViewDataSource: AnyObject {
    func numberOfRows(in tableView: NSTableView) -> Int
    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSColumnSort])
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)?
    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet)
}
extension NSTableViewDataSource {
    public func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSColumnSort]) {}
    public func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? { nil }
    public func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {}
}
@MainActor public protocol NSTableViewDelegate: AnyObject {
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView?
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView?
    func tableViewSelectionDidChange(_ notification: Notification)
    func tableView(_ tableView: NSTableView, shouldReorderColumn columnIndex: Int, toColumn newColumnIndex: Int) -> Bool
    func tableViewColumnDidResize(_ notification: Notification)
    func tableViewColumnDidMove(_ notification: Notification)
}
extension NSTableViewDelegate {
    public func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { nil }
    public func tableViewSelectionDidChange(_ notification: Notification) {}
    public func tableView(_ tableView: NSTableView, shouldReorderColumn columnIndex: Int, toColumn newColumnIndex: Int) -> Bool { true }
    public func tableViewColumnDidResize(_ notification: Notification) {}
    public func tableViewColumnDidMove(_ notification: Notification) {}
}

/// Only has views for the rows that can be seen.
@MainActor open class NSTableView: NSControl {
    public enum Style: Int, Sendable { case automatic, fullWidth, inset, sourceList, plain }
    public enum ColumnAutoresizingStyle: UInt, Sendable { case noColumnAutoresizing, uniformColumnAutoresizingStyle, sequentialColumnAutoresizingStyle, reverseSequentialColumnAutoresizingStyle, lastColumnOnlyAutoresizingStyle, firstColumnOnlyAutoresizingStyle }
    public weak var dataSource: (any NSTableViewDataSource)?, delegate: (any NSTableViewDelegate)?
    public var style = Style.automatic, columnAutoresizingStyle = ColumnAutoresizingStyle.lastColumnOnlyAutoresizingStyle
    public var rowHeight: CGFloat = 24 { didSet { if rowHeight != oldValue { recycleAll(); tile() } } }
    public var intercellSpacing = CGSize(width: 12, height: 0)
    public var usesAlternatingRowBackgroundColors = false, allowsTypeSelect = true, allowsMultipleSelection = false, allowsColumnReordering = true, allowsColumnResizing = true, allowsEmptySelection = true
    public var doubleAction: Selector?
    public var headerView: NSTableHeaderView? = NSTableHeaderView(frame: NSRect(x: 0, y: 0, width: 100, height: 28)) { didSet { headerView?.tableView = self } }
    public private(set) var tableColumns: [NSTableColumn] = []
    public private(set) var clickedRow = -1, clickedColumn = -1
    public private(set) var selectedRowIndexes = IndexSet()
    public private(set) var selectedRow = -1
    private var anchorRow = -1
    private var count = 0
    private var rowViews: [Int: NSTableRowView] = [:]
    private var spareRows: [NSTableRowView] = []
    private var spareCells: [NSUserInterfaceItemIdentifier: [NSView]] = [:]

    public override init(frame: NSRect) { super.init(frame: frame); headerView?.tableView = self }
    public required init?(coder: NSCoder) { fatalError() }
    open override var isFlipped: Bool { true }
    open override var acceptsFirstResponder: Bool { true }

    // MARK: Columns

    public var numberOfColumns: Int { tableColumns.count }
    public var numberOfRows: Int { count }
    public func addTableColumn(_ column: NSTableColumn) {
        column.table = self
        tableColumns.append(column)
        // The rows that are there already have the others.
        for (row, view) in rowViews { addCell(column, to: view, row); view.updateCells() }
        columnsChanged()
    }
    public func removeTableColumn(_ column: NSTableColumn) {
        guard let index = tableColumns.firstIndex(where: { $0 === column }) else { return }
        tableColumns.remove(at: index)
        column.table = nil
        for view in rowViews.values { view.cells.removeValue(forKey: ObjectIdentifier(column)).map(put) }
        columnsChanged()
        saveColumns()
    }
    public func column(withIdentifier identifier: NSUserInterfaceItemIdentifier) -> Int { tableColumns.firstIndex { $0.identifier == identifier } ?? -1 }
    public func moveColumn(_ from: Int, toColumn to: Int) {
        guard from != to, tableColumns.indices.contains(from), tableColumns.indices.contains(to) else { return }
        tableColumns.insert(tableColumns.remove(at: from), at: to)
        columnsChanged()
        delegate?.tableViewColumnDidMove(Notification(name: Notification.Name("NSTableViewColumnDidMove"), object: self))
        saveColumns()
    }
    fileprivate func columnResized(_ column: NSTableColumn) {
        columnsChanged()
        delegate?.tableViewColumnDidResize(Notification(name: Notification.Name("NSTableViewColumnDidResize"), object: self, userInfo: ["NSTableColumn": column]))
        saveColumns()
    }
    private func columnsChanged() { tile(); headerView?.needsDisplay = true; headerView?.needsLayout = true }
    public var autosaveName: String?
    public var autosaveTableColumns = false { didSet { if autosaveTableColumns, !oldValue { restoreColumns() } } }
    private var key: String { "NSTableView Columns \(autosaveName ?? "")" }
    /// Each width given back would save the columns in the order they have before theirs is.
    private var isRestoringColumns = false
    private func saveColumns() { if autosaveTableColumns, !isRestoringColumns, autosaveName != nil { UserDefaults.standard.set(tableColumns.map { "\($0.identifier.rawValue)=\($0.width)" }, forKey: key) } }
    private func restoreColumns() {
        guard let saved = UserDefaults.standard.array(forKey: key) as? [String] else { return }
        isRestoringColumns = true
        defer { isRestoringColumns = false }
        let entries = saved.compactMap { entry in entry.split(separator: "=").count == 2 ? (String(entry.split(separator: "=")[0]), Double(entry.split(separator: "=")[1]) ?? 0) : nil }
        for (name, width) in entries { if let column = tableColumns.first(where: { $0.identifier.rawValue == name }), width > 0 { column.width = width } }
        let order = entries.map(\.0)
        tableColumns = tableColumns.enumerated().sorted { (order.firstIndex(of: $0.element.identifier.rawValue) ?? 1000 + $0.offset) < (order.firstIndex(of: $1.element.identifier.rawValue) ?? 1000 + $1.offset) }.map(\.element)
        columnsChanged()
    }
    public var sortDescriptors: [NSColumnSort] = [] { didSet { headerView?.needsDisplay = true; if sortDescriptors != oldValue { dataSource?.tableView(self, sortDescriptorsDidChange: oldValue) } } }

    // MARK: Places

    private var pitch: CGFloat { rowHeight + intercellSpacing.height }
    public func rect(ofRow row: Int) -> NSRect { row >= 0 && row < count ? NSRect(x: 0, y: CGFloat(row) * pitch, width: bounds.width, height: pitch) : .zero }
    public func rect(ofColumn index: Int) -> NSRect {
        guard tableColumns.indices.contains(index) else { return .zero }
        return NSRect(x: tableColumns[..<index].reduce(0) { $0 + $1.width + intercellSpacing.width }, y: 0, width: tableColumns[index].width + intercellSpacing.width, height: bounds.height)
    }
    public func row(at point: NSPoint) -> Int { let row = Int((point.y / pitch).rounded(.down)); return point.y >= 0 && row < count ? row : -1 }
    public func column(at point: NSPoint) -> Int { tableColumns.indices.first { let r = rect(ofColumn: $0); return point.x >= r.minX && point.x < r.maxX } ?? -1 }
    public func rows(in rect: NSRect) -> NSRange {
        let first = max(0, Int((rect.minY / pitch).rounded(.down))), last = min(count, Int((rect.maxY / pitch).rounded(.up)))
        return rect.height > 0 && last > first ? NSRange(location: first, length: last - first) : NSRange(location: 0, length: 0)
    }
    /// Under the header, it isn't seen.
    open override var visibleRect: NSRect {
        guard let clip = superview as? NSClipView else { return super.visibleRect }
        let area = clip.bounds, top = area.minY + clip.contentInsets.top
        return NSRect(x: area.minX, y: top, width: area.width, height: max(0, area.maxY - top)).intersection(NSRect(origin: .zero, size: CGSize(width: max(bounds.width, area.maxX), height: max(bounds.height, area.maxY))))
    }

    // MARK: Rows

    public func reloadData() { recycleAll(); count = dataSource?.numberOfRows(in: self) ?? 0; selectedRowIndexes = selectedRowIndexes.filteredIndexSet { $0 < count }; if selectedRow >= count { selectedRow = -1 }; tile() }
    public func reloadData(forRowIndexes rows: IndexSet, columnIndexes: IndexSet) { for row in rows { if let view = rowViews.removeValue(forKey: row) { recycle(view) } }; showRows() }
    public func noteNumberOfRowsChanged() { count = dataSource?.numberOfRows(in: self) ?? 0; tile() }
    public func makeView(withIdentifier identifier: NSUserInterfaceItemIdentifier, owner: Any?) -> NSView? {
        if let index = spareRows.lastIndex(where: { $0.identifier == identifier }) { return spareRows.remove(at: index) }
        return spareCells[identifier]?.popLast()
    }
    /// Aside, for another row.
    private func put(_ cell: NSView) { cell.removeFromSuperview(); if let name = cell.identifier { spareCells[name, default: []].append(cell) } }
    private func addCell(_ column: NSTableColumn, to view: NSTableRowView, _ row: Int) { if let cell = delegate?.tableView(self, viewFor: column, row: row) { view.cells[ObjectIdentifier(column)] = cell; view.addSubview(cell) } }
    private func recycle(_ view: NSTableRowView) {
        view.cells.values.forEach(put)
        view.cells = [:]
        view.removeFromSuperview()
        if view.identifier != nil, spareRows.count < 80 { spareRows.append(view) }
    }
    private func recycleAll() { for view in rowViews.values { recycle(view) }; rowViews = [:] }
    public func tile() {
        let width = max(tableColumns.reduce(0) { $0 + $1.width + intercellSpacing.width }, enclosingScrollView?.contentView.bounds.width ?? 0)
        let size = CGSize(width: width, height: CGFloat(count) * pitch)
        if frame.size != size { setFrameSize(size) }
        showRows()
        for view in rowViews.values { place(view) }
        window?.invalidate(self)
    }
    func scrolled() { showRows() }
    private func showRows() {
        guard superview != nil else { return }
        let range = rows(in: (superview as? NSClipView)?.bounds ?? visibleRect)
        for (row, view) in rowViews where !NSLocationInRange(row, range) && !holdsKeyboard(view) { rowViews[row] = nil; recycle(view) }
        for row in range.location..<NSMaxRange(range) where rowViews[row] == nil { makeRow(row) }
    }
    private func holdsKeyboard(_ view: NSView) -> Bool { (window?.firstResponder as? NSView)?.isDescendant(of: view) == true && window?.firstResponder !== self }
    @discardableResult private func makeRow(_ row: Int) -> NSTableRowView {
        let view = delegate?.tableView(self, rowViewForRow: row) ?? NSTableRowView(frame: .zero)
        view.row = row
        rowViews[row] = view
        for column in tableColumns { addCell(column, to: view, row) }
        view.isSelected = selectedRowIndexes.contains(row)
        view.isEmphasized = isEmphasized
        view.updateCells()
        view.needsDisplay = true
        addSubview(view)
        place(view)
        return view
    }
    private func place(_ view: NSTableRowView) {
        view.frame = rect(ofRow: view.row)
        for (index, column) in tableColumns.enumerated() { if let cell = view.cells[ObjectIdentifier(column)] { let r = rect(ofColumn: index); cell.frame = NSRect(x: r.minX + intercellSpacing.width / 2, y: 0, width: column.width, height: rowHeight); if cell.needsLayout { cell.layoutSubtreeIfNeeded() } } }
    }
    public func rowView(atRow row: Int, makeIfNecessary: Bool) -> NSTableRowView? { rowViews[row] ?? (makeIfNecessary && row >= 0 && row < count ? makeRow(row) : nil) }
    public func view(atColumn column: Int, row: Int, makeIfNecessary: Bool) -> NSView? { tableColumns.indices.contains(column) ? rowView(atRow: row, makeIfNecessary: makeIfNecessary)?.cells[ObjectIdentifier(tableColumns[column])] : nil }
    public func enumerateAvailableRowViews(_ body: (NSTableRowView, Int) -> Void) { for (row, view) in rowViews.sorted(by: { $0.key < $1.key }) { body(view, row) } }
    public func scrollRowToVisible(_ row: Int) { if row >= 0, row < count { scrollToVisible(NSRect(x: visibleRect.minX, y: rect(ofRow: row).minY, width: 1, height: pitch)) } }
    public func scrollColumnToVisible(_ column: Int) { let r = rect(ofColumn: column); scrollToVisible(NSRect(x: r.minX, y: visibleRect.minY, width: min(r.width, visibleRect.width), height: 1)) }

    override func renderContent(in context: CGContext) {
        // The stripes go on under the last row.
        let area = (superview as? NSClipView)?.bounds ?? bounds, colors = NSColor.alternatingContentBackgroundColors
        sd_fill_rect(context.sd, area.sd, colors[0].resolved())
        if usesAlternatingRowBackgroundColors {
            let stripe = colors[1].resolved(), first = max(0, Int(area.minY / pitch))
            var row = first | 1
            while CGFloat(row) * pitch < area.maxY { sd_fill_rect(context.sd, SDRect(x: area.minX, y: Double(CGFloat(row) * pitch), width: area.width, height: Double(pitch)), stripe); row += 2 }
        }
        renderSubviews(in: context)
    }

    // MARK: Selection

    private var isEmphasized: Bool { window?.isKeyWindow == true && (window?.firstResponder === self || (window?.firstResponder as? NSView)?.isDescendant(of: self) == true) }
    private func updateRows() { for (row, view) in rowViews { view.isSelected = selectedRowIndexes.contains(row); view.isEmphasized = isEmphasized } }
    open override func becomeFirstResponder() -> Bool { Task { self.updateRows() }; return true }
    open override func resignFirstResponder() -> Bool { Task { self.updateRows() }; return true }
    public func selectRowIndexes(_ rows: IndexSet, byExtendingSelection extends: Bool) {
        let new = (extends ? selectedRowIndexes.union(rows) : rows).filteredIndexSet { $0 >= 0 && $0 < count }
        change(to: new, lead: rows.last.map { new.contains($0) ? $0 : -1 } ?? -1)
    }
    private func change(to rows: IndexSet, lead: Int) {
        selectedRow = rows.contains(lead) ? lead : rows.last ?? -1
        guard rows != selectedRowIndexes else { updateRows(); return }
        selectedRowIndexes = rows
        updateRows()
        delegate?.tableViewSelectionDidChange(Notification(name: Notification.Name("NSTableViewSelectionDidChange"), object: self))
    }
    public func selectAll(_ sender: Any?) { if allowsMultipleSelection { change(to: IndexSet(integersIn: 0..<count), lead: selectedRow) } }
    public func deselectAll(_ sender: Any?) { change(to: [], lead: -1) }
    public func isRowSelected(_ row: Int) -> Bool { selectedRowIndexes.contains(row) }

    private var pressedAt: NSPoint?
    private var collapses = false
    open override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil), row = row(at: point)
        clickedRow = row; clickedColumn = column(at: point)
        pressedAt = point
        collapses = false
        guard row >= 0 else { if event.modifierFlags.isDisjoint(with: [.command, .shift]), allowsEmptySelection { deselectAll(nil) }; return }
        if event.modifierFlags.contains(.command), allowsMultipleSelection {
            var rows = selectedRowIndexes
            if rows.contains(row) { rows.remove(row) } else { rows.insert(row) }
            anchorRow = row
            change(to: rows, lead: row)
        } else if event.modifierFlags.contains(.shift), allowsMultipleSelection, selectedRow >= 0 {
            let from = anchorRow >= 0 && anchorRow < count ? anchorRow : selectedRow
            change(to: IndexSet(integersIn: min(from, row)...max(from, row)), lead: row)
        } else if selectedRowIndexes.contains(row), selectedRowIndexes.count > 1 { collapses = true } else { anchorRow = row; change(to: [row], lead: row) }
    }
    open override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let start = pressedAt, hypot(point.x - start.x, point.y - start.y) > 5, clickedRow >= 0 else { return }
        pressedAt = nil
        let rows = selectedRowIndexes.contains(clickedRow) ? selectedRowIndexes : [clickedRow]
        let taken = rows.prefix(400).compactMap { row in (dataSource?.tableView(self, pasteboardWriterForRow: row) as? NSURL).map { $0 as URL } }
        guard !taken.isEmpty, let window else { return }
        let session = NSDraggingSession(count: taken.count)
        dataSource?.tableView(self, draggingSession: session, willBeginAt: window.convertPoint(toScreen: event.locationInWindow), forRowIndexes: rows)
        let paths = taken.map { Array($0.windowsPath.utf16) + [0] }, scale = window.backingScaleFactor
        let shown = session.items.filter { $0.image != nil }.prefix(12), area = shown.reduce(CGRect.null) { $0.union($1.frame) }
        var image: CGImage?
        if !area.isNull, area.width > 0, let bitmap = CGContext(data: nil, width: Int(area.width * scale), height: Int(area.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue) {
            bitmap.concatenate(CGAffineTransform(a: scale, b: 0, c: 0, d: -scale, tx: 0, ty: area.height * scale))
            for item in shown { bitmap.saveGState(); bitmap.translateBy(x: item.frame.minX - area.minX, y: item.frame.minY - area.minY); item.image?.draw(upright: bitmap, size: item.frame.size, color: nil); bitmap.restoreGState() }
            image = bitmap.makeImage()
        }
        _ = withPointers(paths) { sd_drag_files($0, Int32(paths.count), image?.sd, Double((point.x - area.minX) * scale), Double((point.y - area.minY) * scale)) }
    }
    open override func mouseUp(with event: NSEvent) {
        guard pressedAt != nil, clickedRow >= 0 else { return }
        pressedAt = nil
        if collapses { anchorRow = clickedRow; change(to: [clickedRow], lead: clickedRow) }
        if event.clickCount == 2, let doubleAction { sendAction(doubleAction, to: target) } else if event.clickCount == 1 { sendAction(action, to: target) }
    }
    open override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        clickedRow = row(at: point); clickedColumn = column(at: point)
        return clickedRow >= 0 ? menu : nil
    }
    open override func keyDown(with event: NSEvent) {
        guard count > 0, event.modifierFlags.isDisjoint(with: [.option, .control]) else { return super.keyDown(with: event) }
        let page = max(1, Int(visibleRect.height / pitch) - 1), now = selectedRow
        let next: Int? = switch event.specialKey {
        case .downArrow?: now < 0 ? 0 : event.modifierFlags.contains(.command) ? count - 1 : min(count - 1, now + 1)
        case .upArrow?: now < 0 ? count - 1 : event.modifierFlags.contains(.command) ? 0 : max(0, now - 1)
        case .pageDown?: min(count - 1, max(0, now) + page)
        case .pageUp?: max(0, now - page)
        case .home?: 0
        case .end?: count - 1
        default: nil
        }
        guard let next else { return super.keyDown(with: event) }
        if event.modifierFlags.contains(.shift), allowsMultipleSelection, now >= 0 { let from = anchorRow >= 0 && anchorRow < count ? anchorRow : now; change(to: IndexSet(integersIn: min(from, next)...max(from, next)), lead: next) } else { anchorRow = next; change(to: [next], lead: next) }
        scrollRowToVisible(next)
    }
    public func setDraggingSourceOperationMask(_ mask: NSDragOperation, forLocal: Bool) {}
}
extension NSTableView: KeyWindowWatcher { func keyWindowDidChange() { for (row, view) in rowViewsForWindow { _ = row; view.isEmphasized = window?.isKeyWindow == true && window?.firstResponder === self } } 
    private var rowViewsForWindow: [(Int, NSTableRowView)] { var all: [(Int, NSTableRowView)] = []; enumerateAvailableRowViews { all.append(($1, $0)) }; return all }
}

@MainActor open class NSTableHeaderView: NSView {
    public internal(set) weak var tableView: NSTableView?
    private enum Grab { case edge(Int, CGFloat, CGFloat), title(Int, CGFloat, CGFloat) }
    private var grab: Grab?
    private var moved: (index: Int, dx: CGFloat)? { didSet { needsDisplay = true } }
    open override var isFlipped: Bool { true }
    public func headerRect(ofColumn index: Int) -> NSRect { let r = tableView?.rect(ofColumn: index) ?? .zero; return NSRect(x: r.minX, y: 0, width: r.width, height: bounds.height) }

    private static let background = NSColor(name: nil) { $0.isDark ? NSColor(white: 0.13, alpha: 1) : NSColor(white: 0.985, alpha: 1) }
    open override func draw(_ dirtyRect: NSRect) {
        Self.background.setFill(); bounds.fill()
        NSColor.separatorColor.setFill(); CGRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
        guard let table = tableView else { return }
        for index in table.tableColumns.indices where index != moved?.index { draw(index, at: headerRect(ofColumn: index)) }
        if let moved { let rect = headerRect(ofColumn: moved.index).offsetBy(dx: moved.dx, dy: 0); NSColor.quaternaryLabelColor.setFill(); rect.fill(); draw(moved.index, at: rect) }
    }
    private func draw(_ index: Int, at rect: CGRect) {
        guard let table = tableView else { return }
        let column = table.tableColumns[index], sort = table.sortDescriptors.first, isSorted = sort != nil && sort?.key == column.sortDescriptorPrototype?.key && column.sortDescriptorPrototype != nil
        NSColor.separatorColor.setFill()
        if index < table.tableColumns.count - 1 { CGRect(x: rect.maxX - 0.5, y: 6, width: 1, height: rect.height - 12).fill() }
        let font = NSFont.systemFont(ofSize: 11, weight: isSorted ? .semibold : .medium), style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail; style.alignment = column.headerCell.alignment
        column.title.draw(in: CGRect(x: rect.minX + 8, y: rect.midY - font.lineHeight / 2, width: max(0, rect.width - 16 - (isSorted ? 12 : 0)), height: font.lineHeight), withAttributes: [.font: font, .foregroundColor: isSorted ? NSColor.labelColor : .secondaryLabelColor, .paragraphStyle: style])
        if isSorted { NSImage(systemSymbolName: sort!.ascending ? "chevron.up" : "chevron.down", accessibilityDescription: nil)?.show(in: CGRect(x: rect.maxX - 18, y: rect.midY - 5.5, width: 11, height: 11), color: .secondaryLabelColor) }
    }
    private func edge(at p: CGPoint) -> Int? { guard let table = tableView else { return nil }; return table.tableColumns.indices.first { table.tableColumns[$0].resizingMask.contains(.userResizingMask) && abs(headerRect(ofColumn: $0).maxX - p.x) < 4 } }
    open override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let table = tableView else { return }
        if let index = edge(at: p) { grab = .edge(index, p.x, table.tableColumns[index].width) } else { let index = table.column(at: p); if index >= 0 { grab = .title(index, p.x, 0) } }
    }
    open override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let table = tableView else { return }
        switch grab {
        case .edge(let index, let from, let width)?: table.tableColumns[index].width = width + p.x - from
        case .title(let index, let from, _)?:
            guard table.allowsColumnReordering, moved != nil || abs(p.x - from) > 5, table.delegate?.tableView(table, shouldReorderColumn: index, toColumn: index) ?? true || moved != nil else { return }
            moved = (index, p.x - from)
            let place = headerRect(ofColumn: index).offsetBy(dx: p.x - from, dy: 0).midX, to = table.column(at: CGPoint(x: place, y: 0))
            if to >= 0, to != index, table.delegate?.tableView(table, shouldReorderColumn: index, toColumn: to) ?? true {
                let before = headerRect(ofColumn: index).minX
                table.moveColumn(index, toColumn: to)
                let from = from + headerRect(ofColumn: to).minX - before
                grab = .title(to, from, 0)
                moved = (to, p.x - from)
            }
        case nil: break
        }
    }
    open override func mouseUp(with event: NSEvent) {
        defer { grab = nil; moved = nil }
        guard let table = tableView, case .title(let index, _, _)? = grab, moved == nil, let prototype = table.tableColumns[index].sortDescriptorPrototype else { return }
        let now = table.sortDescriptors.first
        table.sortDescriptors = [now?.key == prototype.key ? NSColumnSort(key: prototype.key, ascending: !(now?.ascending ?? true)) : prototype]
    }
    override func cursor(at point: CGPoint) -> NSCursor? { edge(at: point) != nil ? .resizeLeftRight : .arrow }
    override func tooltip(at point: CGPoint) -> (text: String, area: CGRect)? { tableView.flatMap { t in let i = t.column(at: point); return i >= 0 ? t.tableColumns[i].headerToolTip.map { ($0, headerRect(ofColumn: i)) } : nil } }
}
