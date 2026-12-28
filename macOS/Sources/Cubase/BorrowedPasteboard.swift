import AppKit

/// The clipboard, used for a moment to hand a file over, then given back as it was, unless something else was copied meanwhile.
@MainActor
final class BorrowedPasteboard {
    private let pasteboard: NSPasteboard
    private let former: [[NSPasteboard.PasteboardType: Data]]
    private var changeCount: Int

    init(_ pasteboard: NSPasteboard) {
        self.pasteboard = pasteboard
        former = (pasteboard.pasteboardItems ?? []).map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { type in item.data(forType: type).map { (type, $0) } })
        }
        changeCount = pasteboard.changeCount
    }

    func put(_ file: URL) {
        pasteboard.clearContents()
        pasteboard.writeObjects([file as NSURL])
        // Clipboard managers leave out what has this type (nspasteboard.org).
        pasteboard.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
        changeCount = pasteboard.changeCount
    }

    func giveBack() {
        guard pasteboard.changeCount == changeCount else { return }
        pasteboard.clearContents()
        pasteboard.writeObjects(former.map { contents in
            let item = NSPasteboardItem()
            for (type, data) in contents { item.setData(data, forType: type) }
            return item
        })
        changeCount = pasteboard.changeCount
    }
}
