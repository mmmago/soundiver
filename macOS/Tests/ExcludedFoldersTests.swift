import AppKit
import SwiftUI
import Testing
@testable import Soundiver

@MainActor @Suite struct ExcludedFoldersTests {
    private func wait(until condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<300 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        try #require(condition(), sourceLocation: sourceLocation)
    }

    private func model(_ scratch: borrowing Scratch) async throws -> AppModel {
        // "Doors2" and "Doors.old" are next to "Doors", not in it.
        for name in ["Doors/a", "Doors/Old/b", "Doors2/c", "Doors.old/d", "Rain/Roof/e", "f"] {
            _ = try scratch.tone("Sounds/\(name).wav", frequencies: [440], seconds: 0.1, description: "word\(name.suffix(1))")
        }
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        model.addDatabase(scratch.url.appending(path: "Sounds"))
        try await wait { model.results.count == 6 && model.scans.isEmpty }
        return model
    }

    private func names(_ model: AppModel) throws -> String {
        try model.store.files(model.store.knownFiles(in: model.databases[0].id).values.map(\.id)).map { String($0.name.prefix(1)) }.sorted().joined()
    }

    private func folder(_ path: String, in model: AppModel) throws -> LibraryFilter {
        let folder = try row(path, in: model)
        return LibraryFilter(database: folder.databaseID, path: folder.path)
    }

    private func row(_ path: String, in model: AppModel) throws -> SoundFolder {
        let parent = path.split(separator: "/").dropLast().joined(separator: "/")
        return try #require(model.subfolders(database: model.databases[0].id, path: parent).first { $0.path == path })
    }

    @Test func leavesAFolderOutThenBringsItBack() async throws {
        let scratch = try Scratch(), model = try await model(scratch), id = model.databases[0].id
        // Those left out don't wait for a category any more.
        #expect(model.soundAddition?.fileIDs.count == 6)
        let doors = try folder("Doors", in: model)
        model.scope = .folder(database: id, path: "Doors/Old")
        model.exclude([doors])
        try await wait { model.databases[0].excluded.paths == ["Doors"] && model.databases[0].fileCount == 4 }
        #expect(try names(model) == "cdef")
        #expect(model.scope == .database(id))
        #expect(model.soundAddition?.fileIDs.count == 4)
        #expect(try model.subfolders(database: id, path: "").map(\.name).sorted() == ["Doors.old", "Doors2", "Rain"])
        #expect(try await model.store.search("wordb", in: .all, sort: .name, ascending: true).isEmpty)
        // A scan passes it, also with new sounds in it.
        _ = try scratch.tone("Sounds/Doors/g.wav", frequencies: [440], seconds: 0.1)
        _ = try scratch.tone("Sounds/Rain/h.wav", frequencies: [440], seconds: 0.1)
        model.scan(id)
        try await wait { model.scans.isEmpty && model.databases[0].fileCount == 5 }
        #expect(try names(model) == "cdefh")
        // Kept in the library.
        #expect(try LibraryStore(location: scratch.url.appending(path: "Library.sqlite")).databases()[0].excluded.paths == ["Doors"])
        model.include("Doors", in: model.databases[0])
        try await wait { model.scans.isEmpty && model.databases[0].fileCount == 8 }
        #expect(try names(model) == "abcdefgh" && model.databases[0].excluded.isEmpty)
    }

    /// A folder takes the place of those under it, and one left empty goes too.
    @Test func foldersInsideAndAround() async throws {
        let scratch = try Scratch(), model = try await model(scratch), id = model.databases[0].id
        model.exclude([try folder("Doors/Old", in: model)])
        try await wait { model.databases[0].excluded.paths == ["Doors/Old"] }
        #expect(try names(model) == "acdef")
        model.exclude([try folder("Doors", in: model)])
        try await wait { model.databases[0].excluded.paths == ["Doors"] }
        model.exclude([try folder("Rain/Roof", in: model)])
        try await wait { model.databases[0].excluded.paths == ["Doors", "Rain/Roof"] }
        #expect(try names(model) == "cdf")
        #expect(try model.subfolders(database: id, path: "").map(\.name).sorted() == ["Doors.old", "Doors2"])
    }

    /// While the database is read for the first time: it starts again without the folder.
    @Test func excludesDuringAScan() async throws {
        let scratch = try Scratch()
        for index in 0..<450 { _ = try scratch.tone("Sounds/\(index % 2 == 0 ? "In" : "Out")/\(index).wav", frequencies: [440], seconds: 0.01) }
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        model.addDatabase(scratch.url.appending(path: "Sounds"))
        let id = model.databases[0].id
        #expect(!model.scans.isEmpty)
        model.exclude([LibraryFilter(database: id, path: "Out")])
        try await wait { model.scans.isEmpty && model.databases[0].indexed != nil && model.databases[0].excluded.paths == ["Out"] }
        try await wait { model.databases[0].fileCount == 225 }
        #expect(try model.subfolders(database: id, path: "").map(\.name) == ["In"])
    }

    /// ⌘ and ⇧ select folders together, never with something else. The list stays on the first one.
    @Test func foldersAreSelectedTogether() async throws {
        let scratch = try Scratch(), model = try await model(scratch), id = model.databases[0].id
        func folder(_ path: String) -> LibraryScope { .folder(database: id, path: path) }
        #expect(model.sidebarSelection == [.database(id)])
        // ⌘-click from the database: only the folder.
        model.sidebarSelection = [.database(id), folder("Doors")]
        #expect(model.scope == folder("Doors") && model.selectedFolders.isEmpty)
        model.sidebarSelection = [folder("Doors"), folder("Rain")]
        #expect(model.scope == folder("Doors") && model.sidebarSelection == [folder("Doors"), folder("Rain")])
        // ⇧-click over other rows: only the folders among them.
        model.sidebarSelection = [folder("Doors"), folder("Rain"), folder("Doors/Old"), .database(id), .all]
        #expect(model.sidebarSelection == [folder("Doors"), folder("Rain"), folder("Doors/Old")])
        // One that is inside another goes with it; a folder that isn't selected is on its own.
        #expect(model.foldersActedOn(from: try row("Rain", in: model)).map(\.path) == ["Doors", "Rain"])
        #expect(model.foldersActedOn(from: try row("Doors2", in: model)).map(\.path) == ["Doors2"])
        model.exclude(model.foldersActedOn(from: try row("Rain", in: model)))
        try await wait { model.databases[0].excluded.paths == ["Doors", "Rain"] && model.databases[0].fileCount == 3 }
        try await wait { model.scope == .database(id) && model.selectedFolders.isEmpty }
        #expect(try names(model) == "cdf")
        // Another row, or somewhere else: no longer together.
        model.sidebarSelection = [folder("Doors2"), folder("Doors.old")]
        model.sidebarSelection = [folder("Doors2"), folder("Doors.old"), .all]
        #expect(model.sidebarSelection == [.all])
        model.sidebarSelection = [folder("Doors2"), folder("Doors.old")]
        model.scope = .database(id)
        #expect(model.sidebarSelection == [.database(id)])
        model.sidebarSelection = []
        #expect(model.sidebarSelection == [.database(id)])
    }

    private func views<V: NSView>(_ type: V.Type, in view: NSView) -> [V] { ((view as? V).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) } }

    private func window(_ model: AppModel) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 1280, height: 800), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView(model: model))
        window.orderBack(nil)
        return window
    }

    private func button(_ title: String, in window: NSWindow) async throws -> NSButton {
        try await wait { window.attachedSheet?.contentView.map { self.views(NSButton.self, in: $0).contains { $0.title == title } } == true }
        let content = try #require(window.attachedSheet?.contentView)
        return try #require(views(NSButton.self, in: content).first { $0.title == title })
    }

    /// The checkbox of each dialog is its own, and only counts once the dialog is confirmed.
    @Test func dontWarnMeAgain() async throws {
        let scratch = try Scratch(), model = try await model(scratch), id = model.databases[0].id
        if let addition = model.soundAddition { model.dismiss(addition) }
        let (excluding, removing, channels) = (model.asksBeforeExcluding, model.asksBeforeRemoving, model.warnsAboutChannels)
        defer { (model.asksBeforeExcluding, model.asksBeforeRemoving, model.warnsAboutChannels) = (excluding, removing, channels) }
        (model.asksBeforeExcluding, model.asksBeforeRemoving, model.warnsAboutChannels) = (true, true, true)
        let window = window(model)
        defer { window.close() }
        model.askToExclude([LibraryFilter(database: id, path: "Doors")])
        try await button("Don't warn me again", in: window).performClick(nil)
        try await button("Cancel", in: window).performClick(nil)
        try await wait { window.attachedSheet == nil }
        #expect(model.asksBeforeExcluding && model.databases[0].excluded.isEmpty)
        model.askToExclude([LibraryFilter(database: id, path: "Doors")])
        #expect(try await button("Don't warn me again", in: window).state == .off)
        try await button("Don't warn me again", in: window).performClick(nil)
        try await button("Exclude Folder", in: window).performClick(nil)
        try await wait { model.databases[0].excluded.paths == ["Doors"] && !model.asksBeforeExcluding && window.attachedSheet == nil }
        #expect(model.warnsAboutChannels && model.asksBeforeRemoving)
        // Not asked again.
        model.askToExclude([LibraryFilter(database: id, path: "Rain")])
        #expect(!model.isShowingSidebarDialog)
        try await wait { model.databases[0].excluded.paths == ["Doors", "Rain"] }
        model.askToRemove(model.databases[0])
        try await button("Don't warn me again", in: window).performClick(nil)
        try await button("Remove Database", in: window).performClick(nil)
        try await wait { model.databases.isEmpty && !model.asksBeforeRemoving }
        #expect(model.warnsAboutChannels)
    }

    /// The sheet opens once, whatever the number of rows under the database (on the database's row, SwiftUI opened one for each), and closes for good with its last folder.
    @Test func excludedFoldersOpenOnce() async throws {
        let scratch = try Scratch(), model = try await model(scratch), id = model.databases[0].id
        if let addition = model.soundAddition { model.dismiss(addition) }
        model.exclude([LibraryFilter(database: id, path: "Doors"), LibraryFilter(database: id, path: "Rain")])
        try await wait { model.databases[0].excluded.paths.count == 2 }
        let window = window(model)
        defer { window.close() }
        let content = try #require(window.contentView)
        try await wait { (self.views(NSOutlineView.self, in: content).first?.numberOfRows ?? 0) > 2 }
        let outline = try #require(views(NSOutlineView.self, in: content).first), rows = outline.numberOfRows
        for row in (0..<rows).reversed() where outline.isExpandable(outline.item(atRow: row)) { outline.expandItem(outline.item(atRow: row)) }
        try await wait { outline.numberOfRows > rows }
        var opened = 0
        let observer = NotificationCenter.default.addObserver(forName: NSWindow.willBeginSheetNotification, object: window, queue: nil) { _ in MainActor.assumeIsolated { opened += 1 } }
        defer { NotificationCenter.default.removeObserver(observer) }
        model.show(.excludedFolders(database: id))
        try await wait { window.attachedSheet != nil }
        model.include("Doors", in: model.databases[0])
        try await wait { model.scans.isEmpty && model.databases[0].fileCount == 5 }
        try await Task.sleep(for: .milliseconds(500))
        #expect(opened == 1 && window.attachedSheet != nil)
        #expect(model.soundAddition == nil, "asked once the sheet is closed")
        model.include("Rain", in: model.databases[0])
        try await wait { model.scans.isEmpty && model.databases[0].fileCount == 6 && !model.isShowingSidebarDialog }
        // Then what the scan found, once.
        try await wait { opened == 2 && window.attachedSheet != nil }
        let addition = try #require(model.soundAddition)
        #expect(addition.fileIDs.count == 3)
        model.dismiss(addition)
        try await wait { window.attachedSheet == nil }
        try await Task.sleep(for: .milliseconds(1000))
        #expect(opened == 2 && window.attachedSheet == nil)
    }

    /// In the sidebar itself: its list takes several rows, and lights the ones that the model keeps.
    @Test func sidebarTakesSeveralFolders() async throws {
        let scratch = try Scratch(), model = try await model(scratch), id = model.databases[0].id
        if let addition = model.soundAddition { model.dismiss(addition) }
        let window = window(model)
        defer { window.close() }
        let content = try #require(window.contentView)
        try await wait { (self.views(NSOutlineView.self, in: content).first?.numberOfRows ?? 0) > 2 }
        let outline = try #require(views(NSOutlineView.self, in: content).first), rows = outline.numberOfRows
        for row in (0..<rows).reversed() where outline.isExpandable(outline.item(atRow: row)) { outline.expandItem(outline.item(atRow: row)) }
        // Doors, Doors.old, Doors2 and Rain, under the database.
        try await wait { outline.numberOfRows == rows + 4 }
        #expect(outline.allowsMultipleSelection)
        outline.selectRowIndexes([rows], byExtendingSelection: false)
        try await Task.sleep(for: .milliseconds(300))
        try await wait { model.scope == .folder(database: id, path: "Doors") }
        outline.selectRowIndexes([rows + 3], byExtendingSelection: true)
        try await Task.sleep(for: .milliseconds(300))
        try await wait { model.selectedFolders == [.folder(database: id, path: "Doors"), .folder(database: id, path: "Rain")] }
        #expect(model.scope == .folder(database: id, path: "Doors"))
        try await Task.sleep(for: .milliseconds(300))
        #expect(outline.selectedRowIndexes == [rows, rows + 3])
        try picture("SIDEBAR_FOLDERS_PICTURE", of: content)
        // The database's row, added to them, is on its own.
        outline.selectRowIndexes([rows - 1], byExtendingSelection: true)
        try await wait { model.scope == .database(id) }
        try await wait { outline.selectedRowIndexes == [rows - 1] }
    }

    /// `TEST_RUNNER_EDIT_SETTINGS_PICTURE` and `TEST_RUNNER_EFFECT_LIST_PICTURE`: the Edit settings, and the list of "+ FX".
    @Test func newSettingsPictures() async throws {
        guard ProcessInfo.processInfo.environment["EDIT_SETTINGS_PICTURE"] != nil else { return }
        let scratch = try Scratch(), model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        for (name, view, size) in [("EDIT_SETTINGS_PICTURE", AnyView(EditSettingsView(model: model)), CGSize(width: 620, height: 820)),
                                   ("EFFECT_LIST_PICTURE", AnyView(EffectBrowser(model: model, chain: model.effects, channels: nil) {}), CGSize(width: 400, height: 480))] {
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = NSHostingView(rootView: view.background(.background))
            window.orderBack(nil)
            defer { window.close() }
            try await Task.sleep(for: .seconds(2))
            try picture(name, of: try #require(window.contentView))
        }
    }

    private func picture(_ name: String, of view: NSView) throws {
        guard let path = ProcessInfo.processInfo.environment[name] else { return }
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: URL(filePath: path))
    }

    @Test func sheetPicture() async throws {
        let scratch = try Scratch(), model = try await model(scratch)
        model.exclude([try folder("Doors", in: model)])
        try await wait { !model.databases[0].excluded.isEmpty }
        let renderer = ImageRenderer(content: ExcludedFoldersSheet(model: model, database: model.databases[0]).background(.background))
        let picture = try #require(renderer.nsImage)
        #expect(picture.size.width == 420)
    }
}
