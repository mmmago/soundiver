import SwiftUI

/// An AppKit table: it stays fast with hundreds of thousands of rows.
struct FileTable: NSViewRepresentable {
    let model: AppModel
    let version: Int
    /// Those shown, from left to right.
    let columns: [FileColumn]
    let accentColor: RGBColor?
    let waveColor: RGBColor?
    /// 1 is `rowHeight`.
    let rowScale: Double
    let isPanelShown: Bool

    static let rowHeight: CGFloat = 24
    /// The last column: two squares in the header, with the button of the columns and the panel's (`FileTableHeaderView`). Not a `FileColumn`: its cells are empty.
    static let panelColumn = NSUserInterfaceItemIdentifier("panel")

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = NSTableView()
        table.style = .fullWidth
        table.rowHeight = (Self.rowHeight * rowScale).rounded()
        table.usesAlternatingRowBackgroundColors = true
        table.allowsTypeSelect = false
        table.allowsMultipleSelection = true
        table.allowsColumnReordering = true
        // The column before the panel's squares takes the room that is left (`fitColumns`), as the last column would.
        table.columnAutoresizingStyle = .noColumnAutoresizing
        let header = FileTableHeaderView(frame: table.headerView?.frame ?? NSRect(x: 0, y: 0, width: 100, height: 28))
        header.togglePanel = { [weak model] in model?.isPanelShown.toggle() }
        table.headerView = header
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        let squares = NSTableColumn(identifier: Self.panelColumn)
        squares.title = ""
        squares.minWidth = 2 * header.frame.height
        squares.maxWidth = 2 * header.frame.height
        squares.width = 2 * header.frame.height
        squares.resizingMask = []
        table.addTableColumn(squares)
        // Dragged out as the sounds' own files, only ever copied: a move would take a sound out of its database.
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.setDraggingSourceOperationMask([], forLocal: true)
        table.target = context.coordinator
        table.action = #selector(Coordinator.click)
        table.doubleAction = #selector(Coordinator.doubleClick)
        let menu = NSMenu()
        menu.delegate = context.coordinator
        table.menu = menu
        context.coordinator.table = table
        context.coordinator.columnsButton = FileColumnsButton(model: model, header: header)
        context.coordinator.setColumns(columns)
        model.window.fileTable = table
        model.fileChanged = { [weak coordinator = context.coordinator] in coordinator?.refresh($0) }
        model.filesAvailabilityChanged = { [weak coordinator = context.coordinator] in coordinator?.refreshAvailability() }

        let scrollView = NSScrollView()
        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.clipViewResized),
                                               name: NSView.frameDidChangeNotification, object: scrollView.contentView)
        header.show(isOn: isPanelShown, accentColor: accentColor?.nsColor)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.setColumns(columns)
        context.coordinator.setRowHeight((Self.rowHeight * rowScale).rounded())
        context.coordinator.update(to: version, accentColor: accentColor, waveColor: waveColor)
        (context.coordinator.table?.headerView as? FileTableHeaderView)?.show(isOn: isPanelShown, accentColor: accentColor?.nsColor)
    }

    @MainActor final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        let model: AppModel
        weak var table: NSTableView?
        var columnsButton: FileColumnsButton?
        /// While the columns are being put in place: what the table says of them isn't the user's doing.
        private var isArranging = false
        private var version = -1
        private var accentColor: RGBColor?
        private var waveColor: RGBColor?
        private var isReloading = false
        private var editedID: Int64?
        private var isFitting = false
        /// The click that changed the selection last.
        private var selectingClick: Int?

        init(model: AppModel) { self.model = model }

        func update(to version: Int, accentColor: RGBColor?, waveColor: RGBColor?) {
            guard let table else { return }
            let colorsChanged = accentColor != self.accentColor || waveColor != self.waveColor
            self.accentColor = accentColor
            self.waveColor = waveColor
            if version != self.version {
                self.version = version
                // The first results: the saved widths may be those of another window size.
                if version == 1 { fitColumns() }
                // The selected files stay selected, and keep playing, if they are still in the list.
                isReloading = true
                table.reloadData()
                let selected = Set(model.selectedIDs)
                let rows = selected.isEmpty ? [] : IndexSet(model.results.indices.filter { selected.contains(model.results[$0]) })
                table.selectRowIndexes(rows, byExtendingSelection: false)
                isReloading = false
                // Another tab: where it was scrolled.
                if let scroll = model.pendingListScroll {
                    model.pendingListScroll = nil
                    table.tile()
                    scroll.apply(to: table, results: model.results)
                }
            } else if colorsChanged {
                let waveformColumn = table.column(withIdentifier: .init(FileColumn.waveform.rawValue))
                table.enumerateAvailableRowViews { rowView, row in
                    if let fileRow = rowView as? FileRowView { fileRow.accentColor = accentColor }
                    if waveformColumn >= 0, let thumbnail = table.view(atColumn: waveformColumn, row: row, makeIfNecessary: false) as? ThumbnailView {
                        thumbnail.color = waveColor
                    }
                }
            }
        }

        /// The columns shown, in the table.
        private var shownColumns: [FileColumn] { table?.tableColumns.compactMap { FileColumn(rawValue: $0.identifier.rawValue) } ?? [] }

        /// Shows these, in this order, before the panel's squares. Those that stay keep their cells.
        func setColumns(_ columns: [FileColumn]) {
            guard let table, columns != shownColumns else { return }
            isArranging = true
            for tableColumn in table.tableColumns {
                if let column = FileColumn(rawValue: tableColumn.identifier.rawValue), !columns.contains(column) { table.removeTableColumn(tableColumn) }
            }
            for (index, column) in columns.enumerated() {
                var place = table.column(withIdentifier: .init(column.rawValue))
                if place < 0 {
                    place = table.numberOfColumns
                    table.addTableColumn(Self.makeColumn(column))
                }
                if place != index { table.moveColumn(place, toColumn: index) }
            }
            // The arrow of the sort is only drawn on the columns that are there when it's set.
            isReloading = true
            table.sortDescriptors = []
            table.sortDescriptors = [NSSortDescriptor(key: model.sort.rawValue, ascending: model.sortAscending)]
            isReloading = false
            isArranging = false
            resetWidths()
            (table.headerView as? FileTableHeaderView)?.placeButtons()
        }

        private static func makeColumn(_ column: FileColumn) -> NSTableColumn {
            let tableColumn = NSTableColumn(identifier: .init(column.rawValue))
            tableColumn.title = column.title
            tableColumn.minWidth = column.width.min
            tableColumn.maxWidth = column.width.max
            tableColumn.width = FileColumnChoices.width(of: column)
            tableColumn.headerToolTip = column == .mark ? "Marked files" : column.help.isEmpty ? nil : column.help
            if column == .mark { tableColumn.headerCell.alignment = .center }
            if column.isNumeric { tableColumn.headerCell.alignment = .right }
            if let sort = column.sort { tableColumn.sortDescriptorPrototype = NSSortDescriptor(key: sort.rawValue, ascending: column.sortsAscending) }
            return tableColumn
        }

        /// Each as wide as the user made it, then the last one takes the room that is left: it may not be the one that did.
        private func resetWidths() {
            guard let table else { return }
            isArranging = true
            for tableColumn in table.tableColumns {
                if let column = FileColumn(rawValue: tableColumn.identifier.rawValue) { tableColumn.width = FileColumnChoices.width(of: column) }
            }
            isArranging = false
            fitColumns()
        }

        /// The selected row stays where it is on screen, or else the one at the top.
        func setRowHeight(_ height: CGFloat) {
            guard let table, table.rowHeight != height else { return }
            let visible = table.rows(in: table.visibleRect)
            guard let clipView = table.enclosingScrollView?.contentView, visible.length > 0 else {
                table.rowHeight = height
                return
            }
            let row = visible.contains(table.selectedRow) ? table.selectedRow : visible.location
            let offset = table.rect(ofRow: row).minY - clipView.bounds.minY
            table.rowHeight = height
            table.tile()
            var bounds = clipView.bounds
            bounds.origin.y = table.rect(ofRow: row).minY - offset
            clipView.scroll(to: clipView.constrainBoundsRect(bounds).origin)
            table.enclosingScrollView?.reflectScrolledClipView(clipView)
        }

        func refresh(_ id: Int64) {
            guard let table, id != editedID else { return }
            let visible = table.rows(in: table.visibleRect)
            guard let range = Range(visible), let row = range.first(where: { $0 < model.results.count && model.results[$0] == id }) else { return }
            table.reloadData(forRowIndexes: [row], columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
        }

        /// Fades the waveforms on screen whose file was lost or found again, when a disk comes or goes.
        func refreshAvailability() {
            guard let table else { return }
            let column = table.column(withIdentifier: .init(FileColumn.waveform.rawValue))
            guard column >= 0 else { return }
            table.enumerateAvailableRowViews { _, row in
                guard let view = table.view(atColumn: column, row: row, makeIfNecessary: false) as? ThumbnailView,
                      let file = model.file(at: row) else { return }
                view.setMissing(Self.isMissing(file), animated: true)
            }
        }

        private static func isMissing(_ file: SoundFile) -> Bool {
            !FileManager.default.fileExists(atPath: file.path)
        }

        func numberOfRows(in tableView: NSTableView) -> Int { model.results.count }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let rowView = tableView.makeView(withIdentifier: .init("FileRow"), owner: nil) as? FileRowView ?? {
                let view = FileRowView()
                view.identifier = .init("FileRow")
                return view
            }()
            rowView.accentColor = accentColor
            return rowView
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let tableColumn, let column = FileColumn(rawValue: tableColumn.identifier.rawValue), let file = model.file(at: row) else { return nil }
            if column == .mark {
                let cell = tableView.makeView(withIdentifier: tableColumn.identifier, owner: nil) as? MarkCell ?? MarkCell(identifier: tableColumn.identifier)
                cell.show(isMarked: file.isMarked) { [weak self] in self?.setMarked(!file.isMarked, around: file.id) }
                return cell
            }
            if column == .description {
                let cell = tableView.makeView(withIdentifier: tableColumn.identifier, owner: nil) as? EditableCell ?? EditableCell(identifier: tableColumn.identifier)
                cell.show(file.description, toolTip: file.hasCustomDescription
                    ? "\(file.description)\n\nEdited in Soundiver. In the file: \(file.fileDescription.isEmpty ? "no description" : file.fileDescription)" : file.description)
                return cell
            }
            if column == .name {
                let cell = tableView.makeView(withIdentifier: tableColumn.identifier, owner: nil) as? EditableCell
                    ?? EditableCell(identifier: tableColumn.identifier, color: .labelColor, lineBreak: .byTruncatingMiddle)
                cell.show(file.name, toolTip: file.name)
                return cell
            }
            if column == .waveform {
                let view = tableView.makeView(withIdentifier: tableColumn.identifier, owner: nil) as? ThumbnailView ?? ThumbnailView(identifier: tableColumn.identifier)
                view.thumbnail = file.thumbnail
                view.color = waveColor
                view.setMissing(Self.isMissing(file), animated: false)
                model.needsThumbnail(file)
                return view
            }
            let cell = tableView.makeView(withIdentifier: tableColumn.identifier, owner: nil) as? NSTableCellView ?? makeCell(column, tableColumn.identifier)
            let text = model.text(of: column, for: file)
            cell.textField?.stringValue = text
            cell.toolTip = FileColumn.standard.contains(column) || text.isEmpty ? nil : text
            if column.isInFile { model.needsDetails(file) }
            return cell
        }

        private func makeCell(_ column: FileColumn, _ identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
            let cell = NSTableCellView()
            cell.identifier = identifier
            let label = NSTextField(labelWithString: "")
            label.lineBreakMode = .byTruncatingTail
            label.alignment = column.isNumeric ? .right : .left
            label.font = column.hasMonospacedDigits ? .monospacedDigitSystemFont(ofSize: 12, weight: .regular) : .systemFont(ofSize: 12)
            label.textColor = .secondaryLabelColor
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            cell.textField = label
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isReloading, let table else { return }
            selectingClick = Self.currentClick
            let rows = table.selectedRowIndexes
            let ids = rows.map { model.results[$0] }
            // ⌘A leaves the current sound alone. Otherwise the last row that was clicked is the one to hear.
            let isEverything = rows.count > 1 && rows.count == model.results.count
            model.select(ids, showing: isEverything ? model.file : model.file(at: table.selectedRow))
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !isReloading, let descriptor = tableView.sortDescriptors.first, let sort = descriptor.key.flatMap(FileSort.init) else { return }
            model.sort(by: sort, ascending: descriptor.ascending)
        }

        /// The marks stay on the left, the panel's squares on the right.
        func tableView(_ tableView: NSTableView, shouldReorderColumn columnIndex: Int, toColumn newColumnIndex: Int) -> Bool {
            let identifier = tableView.tableColumns[columnIndex].identifier
            return identifier.rawValue != FileColumn.mark.rawValue && identifier != FileTable.panelColumn
                && (newColumnIndex != 0 || tableView.tableColumns[0].identifier.rawValue != FileColumn.mark.rawValue)
                && newColumnIndex < tableView.numberOfColumns - 1
        }

        /// Resized by the user, a column keeps its width, but for the last one, which has the room that is left.
        func tableViewColumnDidResize(_ notification: Notification) {
            guard !isArranging, !isFitting else { return }
            if model.isAtHome, let table, let tableColumn = notification.userInfo?["NSTableColumn"] as? NSTableColumn, let column = FileColumn(rawValue: tableColumn.identifier.rawValue),
               table.numberOfColumns >= 2, tableColumn !== table.tableColumns[table.numberOfColumns - 2] {
                FileColumnChoices.saveWidth(tableColumn.width, of: column)
            }
            fitColumns()
            (table?.headerView as? FileTableHeaderView)?.placeButtons()
        }

        func tableViewColumnDidMove(_ notification: Notification) {
            guard !isArranging else { return }
            model.fileColumns.reorder(shownColumns)
            resetWidths()
            (table?.headerView as? FileTableHeaderView)?.placeButtons()
        }

        @objc func clipViewResized() {
            fitColumns()
            (table?.headerView as? FileTableHeaderView)?.placeButtons()
        }

        /// The column before the panel's squares takes the room that is left, down to its minimum: the columns end at the right edge,
        /// or the list scrolls sideways.
        private func fitColumns() {
            guard !isFitting, let table, let clipView = table.enclosingScrollView?.contentView, table.numberOfColumns >= 2 else { return }
            isFitting = true
            defer { isFitting = false }
            let filler = table.tableColumns[table.numberOfColumns - 2]
            let used = table.tableColumns.reduce(0) { $0 + $1.width + table.intercellSpacing.width }
            let width = min(max(filler.width + clipView.bounds.width - used, filler.minWidth), filler.maxWidth)
            if abs(width - filler.width) >= 0.5 { filler.width = width }
        }

        // MARK: Dragging out

        /// The sound's own file, as it is: nothing is rendered nor copied. Missing files can't be dragged.
        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
            guard editedID == nil, let file = model.file(at: row), FileManager.default.fileExists(atPath: file.path) else { return nil }
            return file.url as NSURL
        }

        /// Whatever column the row was taken by, each sound is dragged as its waveform, centred under the mouse, one under the other
        /// from the row that was taken.
        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
            guard let window = tableView.window else { return }
            let mouse = tableView.convert(window.convertPoint(fromScreen: screenPoint), from: nil)
            // The rows that have an item, in the same order.
            let rows = rowIndexes.filter { row in model.file(at: row).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }
            let column = tableView.column(withIdentifier: .init(FileColumn.waveform.rawValue))
            let size = NSSize(width: column >= 0 ? tableView.tableColumns[column].width : FileColumn.waveform.width.ideal, height: tableView.rowHeight)
            let taken = rows.firstIndex(of: tableView.row(at: mouse)) ?? 0
            let top = tableView.rect(ofRow: rows.indices.contains(taken) ? rows[taken] : tableView.row(at: mouse)).minY
            session.enumerateDraggingItems(options: [], for: tableView, classes: [NSPasteboardItem.self], searchOptions: [:]) { item, index, _ in
                guard rows.indices.contains(index), let file = self.model.file(at: rows[index]) else { return }
                let frame = NSRect(x: mouse.x - size.width / 2, y: top + CGFloat(index - taken) * size.height, width: size.width, height: size.height)
                item.setDraggingFrame(frame, contents: self.waveformImage(of: file, size: size, appearance: tableView.effectiveAppearance))
            }
        }

        /// The list's waveform of `file`, as a cell of an unselected row draws it.
        private func waveformImage(of file: SoundFile, size: NSSize, appearance: NSAppearance) -> NSImage {
            let view = ThumbnailView(identifier: .init("dragged"))
            view.frame = NSRect(origin: .zero, size: size)
            view.thumbnail = file.thumbnail
            view.color = waveColor
            let image = NSImage(size: size)
            appearance.performAsCurrentDrawingAppearance {
                guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                image.addRepresentation(bitmap)
            }
            return image
        }

        // MARK: Marks, names and descriptions

        /// What is done to a selected file is done to the whole selection.
        private func targets(of id: Int64) -> [Int64] { model.selectedIDs.contains(id) ? model.selectedIDs : [id] }

        private func setMarked(_ isMarked: Bool, around id: Int64) { model.setMarked(isMarked, for: targets(of: id)) }

        /// The same number from the mouse down to the mouse up.
        private static var currentClick: Int? {
            guard let event = NSApp.currentEvent, [.leftMouseDown, .leftMouseUp, .leftMouseDragged].contains(event.type) else { return nil }
            return event.eventNumber
        }

        /// On the sound already shown, back to where the searched words are said. On another one, its selection has done it.
        @objc func click() {
            guard let table, table.clickedRow >= 0, table.clickedRow < model.results.count, table.selectedRowIndexes == [table.clickedRow],
                  model.results[table.clickedRow] == model.file?.id, let click = Self.currentClick, click != selectingClick else { return }
            model.goToFirstPassage()
        }

        @objc func doubleClick() {
            guard let table, table.clickedColumn >= 0, model.file(at: table.clickedRow) != nil,
                  let column = FileColumn(rawValue: table.tableColumns[table.clickedColumn].identifier.rawValue),
                  column == .name || column == .description else { return }
            edit(column, row: table.clickedRow)
        }

        @objc private func editDescription() {
            guard let table else { return }
            edit(.description, row: table.clickedRow)
        }

        @objc private func renameFile() {
            guard let table else { return }
            edit(.name, row: table.clickedRow)
        }

        /// Names are renamed on disk. Descriptions are only written in the library.
        private func edit(_ column: FileColumn, row: Int) {
            guard let table, let file = model.file(at: row) else { return }
            let index = table.column(withIdentifier: .init(column.rawValue))
            guard index >= 0 else { return }
            table.scrollRowToVisible(row)
            // Only when it starts out of view: the names stay visible.
            if !(table.visibleRect.minX..<table.visibleRect.maxX - 80).contains(table.rect(ofColumn: index).minX) { table.scrollColumnToVisible(index) }
            guard let cell = table.view(atColumn: index, row: row, makeIfNecessary: true) as? EditableCell, !cell.isEditing else { return }
            editedID = file.id
            model.isEditingText = true
            // As in the Finder: the name without its extension.
            let stem = (file.name as NSString).deletingPathExtension
            let selection = column == .name && !stem.isEmpty ? NSRange(location: 0, length: (stem as NSString).length) : nil
            cell.edit(selecting: selection) { [weak self] text in
                guard let self else { return }
                editedID = nil
                model.isEditingText = false
                switch column {
                case .name:
                    if let text, text != file.name { model.rename(file.id, to: text) } else { refresh(file.id) }
                default:
                    if let text, text != file.description { model.setDescription(text, for: file.id) } else { refresh(file.id) }
                }
            }
        }

        // MARK: Menu

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let table, let file = model.file(at: table.clickedRow) else { return }
            add(file.isMarked ? "Remove Mark" : "Mark", #selector(toggleMark), to: menu)
            add("Rename", #selector(renameFile), to: menu)
            if table.column(withIdentifier: .init(FileColumn.description.rawValue)) >= 0 { add("Edit Description", #selector(editDescription), to: menu) }
            if file.hasCustomDescription { add("Use the Description of the File", #selector(resetDescription), to: menu) }
            addCategorySubmenu(for: file, to: menu)
            menu.addItem(.separator())
            add("Show in Finder", #selector(reveal), to: menu)
        }

        private func addCategorySubmenu(for file: SoundFile, to menu: NSMenu) {
            let parent = NSMenuItem(title: "Set Category", action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: "Set Category")
            for category in model.categories {
                let item = NSMenuItem(title: category.name, action: #selector(assignCategory(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = NSNumber(value: category.id)
                if file.categoryID == category.id { item.state = .on }
                submenu.addItem(item)
            }
            if !model.categories.isEmpty { submenu.addItem(.separator()) }
            if file.categoryID != nil {
                let none = NSMenuItem(title: "None", action: #selector(clearCategory), keyEquivalent: "")
                none.target = self
                submenu.addItem(none)
                submenu.addItem(.separator())
            }
            let create = NSMenuItem(title: "New Category…", action: #selector(newCategoryForSelection), keyEquivalent: "")
            create.target = self
            submenu.addItem(create)
            parent.submenu = submenu
            menu.addItem(parent)
        }

        private func add(_ title: String, _ action: Selector, to menu: NSMenu) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }

        @objc private func assignCategory(_ sender: NSMenuItem) {
            guard let table, let file = model.file(at: table.clickedRow),
                  let categoryID = (sender.representedObject as? NSNumber)?.int64Value else { return }
            model.setCategory(categoryID, for: targets(of: file.id))
        }

        @objc private func clearCategory() {
            guard let table, let file = model.file(at: table.clickedRow) else { return }
            model.setCategory(nil, for: targets(of: file.id))
        }

        @objc private func newCategoryForSelection() {
            guard let table, let file = model.file(at: table.clickedRow) else { return }
            model.promptNewCategory(assigningTo: targets(of: file.id))
        }

        @objc private func toggleMark() {
            guard let table, let file = model.file(at: table.clickedRow) else { return }
            setMarked(!file.isMarked, around: file.id)
        }

        @objc private func resetDescription() {
            guard let table, let file = model.file(at: table.clickedRow) else { return }
            model.setDescription(nil, for: file.id)
        }

        @objc private func reveal() {
            guard let table, let file = model.file(at: table.clickedRow) else { return }
            model.reveal(targets(of: file.id))
        }
    }
}
