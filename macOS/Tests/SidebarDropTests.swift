import AppKit
import SwiftUI
import Testing
@testable import Soundiver

/// Something dragged from the Finder, for a view that is asked by hand.
@MainActor private final class FileDrag: NSObject, @MainActor NSDraggingInfo {
    let draggingPasteboard = NSPasteboard(name: .init("SoundiverTests-\(UUID().uuidString)"))
    let draggingLocation: NSPoint
    weak var draggingDestinationWindow: NSWindow?

    init(_ files: [URL], at location: NSPoint, in window: NSWindow) {
        draggingLocation = location
        draggingDestinationWindow = window
        super.init()
        draggingPasteboard.clearContents()
        draggingPasteboard.writeObjects(files as [NSURL])
    }

    var draggingSourceOperationMask: NSDragOperation { .every }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {
        draggingPasteboard.readObjects(forClasses: classes, options: searchOptions)?.enumerated().forEach { index, object in
            guard let writer = object as? NSPasteboardWriting else { return }
            var stop: ObjCBool = false
            block(NSDraggingItem(pasteboardWriter: writer), index, &stop)
        }
    }
}

@MainActor @Suite struct SidebarDropTests {
    private func wait(until condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(25)) }
        try #require(condition())
    }

    private func views<V: NSView>(_ type: V.Type, in view: NSView) -> [V] { (view as? V).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) } }

    private func window(_ view: some View) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 1280, height: 800), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.contentView = NSHostingView(rootView: view)
        window.orderBack(nil)
        return window
    }

    /// The view that AppKit gives a drag of files to: a list may take it before what is around it.
    private func viewForDrag(at point: NSPoint, in content: NSView) -> NSView? {
        typealias Find = @convention(c) (NSView, Selector, UnsafeMutablePointer<NSPoint>, NSSet) -> NSView?
        let selector = Selector(("_hitTest:dragTypes:"))
        guard content.responds(to: selector) else { return nil }
        var point = point
        return unsafeBitCast(content.method(for: selector), to: Find.self)(content, selector, &point, [NSPasteboard.PasteboardType.fileURL.rawValue])
    }

    @Test func onlyFoldersAreAdded() async throws {
        let scratch = try Scratch()
        let sound = try scratch.tone("One/a.wav", frequencies: [440], seconds: 0.1)
        _ = try scratch.tone("Two/b.wav", frequencies: [440], seconds: 0.1)
        _ = try scratch.tone("Song.logicx/c.wav", frequencies: [440], seconds: 0.1)
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        #expect(!model.addDatabases([sound, scratch.url.appending(path: "Song.logicx"), scratch.url.appending(path: "Nowhere")]))
        #expect(model.databases.isEmpty)
        #expect(model.addDatabases([sound, scratch.url.appending(path: "One"), scratch.url.appending(path: "Two")]))
        try await wait { model.scans.isEmpty && model.databases.map(\.fileCount) == [1, 1] }
        #expect(model.databases.map(\.name) == ["One", "Two"])
    }

    /// Anywhere on the sidebar: over its list, or its button.
    @Test(arguments: [0.5, 0.95]) func takesAFolder(height: Double) async throws {
        let scratch = try Scratch()
        _ = try scratch.tone("One/a.wav", frequencies: [440], seconds: 0.1)
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        let window = window(SidebarView(model: model).frame(width: 267))
        defer { window.close() }
        let content = try #require(window.contentView)
        try await wait { !self.views(NSOutlineView.self, in: content).isEmpty }
        let point = NSPoint(x: content.bounds.midX, y: 800 * (1 - height))
        let drag = FileDrag([scratch.url.appending(path: "One")], at: point, in: window)
        let target = try #require(viewForDrag(at: point, in: content))
        #expect(target is FolderDropNSView && !(content.hitTest(point) is FolderDropNSView), "the clicks go through")
        let sound = FileDrag([scratch.url.appending(path: "One/a.wav")], at: point, in: window)
        #expect(target.draggingEntered(sound) == [])
        #expect(target.draggingEntered(drag) != [])
        _ = target.draggingUpdated(drag)
        #expect(target.prepareForDragOperation(drag))
        #expect(target.performDragOperation(drag))
        target.concludeDragOperation(drag)
        try await wait { model.databases.map(\.name) == ["One"] && model.scans.isEmpty }
    }

    /// "Local sounds" is level with the search field, which leaves the height of a title bar over it to move the window.
    @Test func sidebarIsLevelWithTheSearchField() async throws {
        let scratch = try Scratch(), model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        let window = window(ContentView(model: model))
        defer { window.close() }
        let content = try #require(window.contentView)
        try await wait { (self.views(NSOutlineView.self, in: content).first?.numberOfRows ?? 0) > 0 && !self.views(WindowDragBlockerNSView.self, in: content).isEmpty }
        content.layoutSubtreeIfNeeded()
        let outline = try #require(views(NSOutlineView.self, in: content).first), field = try #require(views(WindowDragBlockerNSView.self, in: content).first)
        let row = outline.convert(outline.rect(ofRow: 0), to: nil), search = field.convert(field.bounds, to: nil)
        #expect(abs(row.midY - search.midY) <= 1, "\(row) \(search)")
        #expect(abs(content.bounds.height - search.maxY - FileListBar.topRoom) < 0.5)
    }
}
