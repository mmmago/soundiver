import SwiftUI

/// What the header of the file list opens to choose its columns: the panel of its button (`FileColumnsMenu`), and the menu of a right-click on its titles, for a preset or one column at once.
@MainActor final class FileColumnsButton: NSObject, NSMenuDelegate {
    private let model: AppModel
    private weak var header: FileTableHeaderView?
    private var popover: NSPopover?

    init(model: AppModel, header: FileTableHeaderView) {
        self.model = model
        self.header = header
        super.init()
        header.chooseColumns = { [weak self] in self?.togglePanel() }
        let menu = NSMenu()
        menu.delegate = self
        header.menu = menu
    }

    @objc private func togglePanel() {
        if let popover, popover.isShown { return popover.close() }
        guard let header else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: FileColumnsMenu(model: model)
            .tint(model.effectiveAccentColor.color)
            .environment(\.customAccentColor, model.effectiveAccentColor))
        popover.show(relativeTo: header.columnsButtonFrame, of: header, preferredEdge: .maxY)
        self.popover = popover
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let choices = model.fileColumns
        for preset in choices.allPresets {
            // The user's come after a line.
            if preset == choices.presets.first { menu.addItem(.separator()) }
            add(preset.name, #selector(showPreset), preset.name, isOn: choices.isShown(preset), to: menu)
        }
        menu.addItem(.separator())
        for group in FileColumnGroup.allCases {
            let submenu = NSMenu(title: group.rawValue)
            submenu.autoenablesItems = false
            for column in group.columns {
                let item = add(column.longTitle, #selector(toggleColumn), column.rawValue, isOn: choices.isShown(column), to: submenu)
                item.isEnabled = column != .name
                item.toolTip = column.help
            }
            let parent = NSMenuItem(title: group.rawValue, action: nil, keyEquivalent: "")
            parent.submenu = submenu
            menu.addItem(parent)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Customize Columns…", action: #selector(togglePanel), keyEquivalent: "").target = self
    }

    @discardableResult private func add(_ title: String, _ action: Selector, _ value: String, isOn: Bool, to menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = value
        item.state = isOn ? .on : .off
        menu.addItem(item)
        return item
    }

    @objc private func showPreset(_ sender: NSMenuItem) {
        guard let preset = model.fileColumns.allPresets.first(where: { $0.name == sender.representedObject as? String }) else { return }
        model.fileColumns.show(preset)
    }

    @objc private func toggleColumn(_ sender: NSMenuItem) {
        guard let column = (sender.representedObject as? String).flatMap(FileColumn.init) else { return }
        model.fileColumns.set(column, shown: !model.fileColumns.isShown(column))
    }
}
