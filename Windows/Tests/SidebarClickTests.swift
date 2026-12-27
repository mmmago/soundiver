import SoundiverKit
import SwiftUI
import Synchronization
import Testing
@testable import Soundiver

/// What `ExcludedFoldersTests` asks AppKit's lists and alerts on the Mac: here with clicks, where the kit's are.
@MainActor @Suite(.serialized) struct SidebarClickTests {
    private func wait(until condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<300 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        try #require(condition(), sourceLocation: sourceLocation)
    }

    private func model(_ scratch: borrowing Scratch) async throws -> AppModel {
        for name in ["Doors/a", "Doors2/c", "Hail/d", "Rain/e", "f"] { _ = try scratch.tone("Sounds/\(name).wav", frequencies: [440], seconds: 0.1) }
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        model.addDatabase(scratch.url.appending(path: "Sounds"))
        try await wait { model.results.count == 5 && model.scans.isEmpty }
        if let addition = model.soundAddition { model.dismiss(addition) }
        return model
    }

    private func window(_ model: AppModel) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 1280, height: 760), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView(model: model))
        window.orderFront(nil)
        return window
    }

    private func click(_ words: String, in window: NSWindow, _ flags: NSEvent.ModifierFlags = [], sourceLocation: SourceLocation = #_sourceLocation) async throws {
        // Once it doesn't move any more: the folders slide as they open.
        var frame = NSRect.zero, still = 0
        try await wait(until: {
            let now = window.frame(of: words)
            still = now != nil && now == frame ? still + 1 : 0
            frame = now ?? .zero
            return still >= 10
        }, sourceLocation: sourceLocation)
        try await click(NSPoint(x: frame.midX, y: frame.midY), in: window, flags)
    }

    private func click(_ place: NSPoint, in window: NSWindow, _ flags: NSEvent.ModifierFlags = []) async throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.postEvent(NSEvent.mouseEvent(with: type, location: place, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
            try await Task.sleep(for: .milliseconds(60))
        }
    }

    private func dialog(of window: NSWindow) async throws -> NSWindow {
        try await wait { window.attachedSheet?.isVisible == true }
        return window.attachedSheet!
    }

    /// Ctrl for one more or one less, ⇧ for those up to there, and a click alone for that one only.
    @Test func takesSeveralFolders() async throws {
        let scratch = try Scratch(), model = try await model(scratch), id = model.databases[0].id, window = window(model)
        defer { window.close() }
        func folders(_ paths: String...) -> Set<LibraryScope> { Set(paths.map { .folder(database: id, path: $0) }) }
        // Its folders are shown by the button before its name.
        try await wait { window.frame(of: "Sounds Sounds 5") != nil }
        let row = window.frame(of: "Sounds Sounds 5")!
        for x in [row.minX - 2, row.minX + 6] where window.frame(of: "Doors") == nil { try await click(NSPoint(x: x, y: row.midY), in: window) }
        try await click("Doors", in: window)
        try await wait { model.sidebarSelection == folders("Doors") }
        try await click("Hail", in: window, .command)
        try await wait { model.selectedFolders == folders("Doors", "Hail") }
        #expect(model.scope == .folder(database: id, path: "Doors"))
        try await click("Hail", in: window, .command)
        try await wait { model.sidebarSelection == folders("Doors") }
        try await click("Doors2", in: window)
        try await click("Rain", in: window, .shift)
        try await wait { model.selectedFolders == folders("Doors2", "Hail", "Rain") }
        // From the same one, the other way.
        try await click("Doors", in: window, .shift)
        try await wait { model.selectedFolders == folders("Doors", "Doors2") }
        try await click("Rain", in: window, .command)
        try await wait { model.selectedFolders == folders("Doors", "Doors2", "Rain") }
        try await click("Local sounds", in: window, .command)
        try await wait { model.sidebarSelection == [.all] }
        try await click("Rain", in: window)
        try await wait { model.sidebarSelection == folders("Rain") }
    }

    /// The checkbox of each dialog is its own, and only counts once the dialog is confirmed.
    @Test func dontWarnMeAgain() async throws {
        let scratch = try Scratch(), model = try await model(scratch), id = model.databases[0].id
        let (excluding, removing, channels) = (model.asksBeforeExcluding, model.asksBeforeRemoving, model.warnsAboutChannels)
        defer { (model.asksBeforeExcluding, model.asksBeforeRemoving, model.warnsAboutChannels) = (excluding, removing, channels) }
        (model.asksBeforeExcluding, model.asksBeforeRemoving, model.warnsAboutChannels) = (true, true, true)
        let window = window(model)
        defer { window.close() }
        model.askToExclude([LibraryFilter(database: id, path: "Doors")])
        var open = try await dialog(of: window)
        try await click("Don't warn me again", in: open)
        try await click("Cancel", in: open)
        try await wait { window.attachedSheet == nil }
        #expect(model.asksBeforeExcluding && model.databases[0].excluded.isEmpty)
        // Off again when it opens.
        model.askToExclude([LibraryFilter(database: id, path: "Doors")])
        open = try await dialog(of: window)
        try await click("Exclude Folder", in: open)
        try await wait { model.databases[0].excluded.paths == ["Doors"] && window.attachedSheet == nil }
        #expect(model.asksBeforeExcluding)
        model.askToExclude([LibraryFilter(database: id, path: "Doors2")])
        open = try await dialog(of: window)
        try await click("Don't warn me again", in: open)
        try await click("Exclude Folder", in: open)
        try await wait { model.databases[0].excluded.paths == ["Doors", "Doors2"] && !model.asksBeforeExcluding && window.attachedSheet == nil }
        #expect(model.warnsAboutChannels && model.asksBeforeRemoving)
        // Not asked again.
        model.askToExclude([LibraryFilter(database: id, path: "Rain")])
        #expect(!model.isShowingSidebarDialog)
        try await wait { model.databases[0].excluded.paths == ["Doors", "Doors2", "Rain"] }
        model.askToRemove(model.databases[0])
        open = try await dialog(of: window)
        try await click("Don't warn me again", in: open)
        try await click("Remove Database", in: open)
        try await wait { model.databases.isEmpty && !model.asksBeforeRemoving }
        #expect(model.warnsAboutChannels)
    }

    /// The sheet opens once, stays while folders are brought back, and closes for good with the last one.
    @Test func excludedFoldersOpenOnce() async throws {
        let scratch = try Scratch(), model = try await model(scratch), id = model.databases[0].id
        model.exclude([LibraryFilter(database: id, path: "Doors"), LibraryFilter(database: id, path: "Rain")])
        try await wait { model.databases[0].excluded.paths.count == 2 }
        let window = window(model)
        defer { window.close() }
        var opened = 0
        let observer = NotificationCenter.default.addObserver(forName: NSWindow.willBeginSheetNotification, object: window, queue: nil) { _ in MainActor.assumeIsolated { opened += 1 } }
        defer { NotificationCenter.default.removeObserver(observer) }
        model.show(.excludedFolders(database: id))
        let sheet = try await dialog(of: window)
        #expect(sheet.frame(of: "Doors") != nil && sheet.frame(of: "Rain") != nil)
        model.include("Doors", in: model.databases[0])
        try await wait { model.scans.isEmpty && model.databases[0].fileCount == 4 }
        try await Task.sleep(for: .milliseconds(500))
        #expect(opened == 1 && window.attachedSheet === sheet)
        #expect(sheet.frame(of: "Doors") == nil && sheet.frame(of: "Rain") != nil)
        try await click("Bring Back", in: sheet)
        try await wait { model.scans.isEmpty && model.databases[0].fileCount == 5 && !model.isShowingSidebarDialog }
        // Then what the scan found, once.
        try await wait { opened == 2 && window.attachedSheet != nil }
        model.dismiss(try #require(model.soundAddition))
        try await wait { window.attachedSheet == nil }
        try await Task.sleep(for: .milliseconds(800))
        #expect(opened == 2 && window.attachedSheet == nil)
    }

    private final class Watched: NSView {
        var entered = 0, exited = 0
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with event: NSEvent) { entered += 1 }
        override func mouseExited(with event: NSEvent) { exited += 1 }
    }

    /// A view that only makes its tracking area when it's asked to, as the Mac's do, hears of the mouse.
    @Test func viewsHearOfTheMouse() async throws {
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderBack(nil)
        defer { window.close() }
        let view = Watched(frame: NSRect(x: 100, y: 50, width: 100, height: 100))
        window.contentView = NSView(frame: .zero)
        window.contentView?.addSubview(view)
        for x in [20.0, 150, 160, 280] {
            NSApp.postEvent(NSEvent.mouseEvent(with: .mouseMoved, location: NSPoint(x: x, y: 100), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!, atStart: false)
            try await Task.sleep(for: .milliseconds(40))
        }
        #expect(view.entered == 1 && view.exited == 1)
    }

    /// Windows doesn't say it: the kit looks.
    @Test func hearsOfAnAppThatCloses() async throws {
        let closed = Mutex<[String]>([]), center = NSWorkspace.shared.notificationCenter
        let observer = center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { note in
            if let name = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier { closed.withLock { $0.append(name) } }
        }
        defer { center.removeObserver(observer) }
        let scratch = try Scratch(), program = scratch.url.appending(path: "Ableton Live 99 Test.exe")
        try FileManager.default.copyItem(at: URL(filePath: "C:\\Windows\\System32\\PING.EXE"), to: program)
        let app = QuietProcess()
        app.executableURL = program
        app.arguments = ["-n", "30", "127.0.0.1"]
        try app.run()
        try await wait { SpotTarget.abletonLive.isRunning }
        #expect(!SpotTarget.reaper.isApp("Ableton Live 99 Test.exe"))
        // Seen at least once.
        try await Task.sleep(for: .seconds(4))
        #expect(!closed.withLock { $0.contains { $0.hasPrefix("Ableton") } })
        app.terminate()
        try await wait { closed.withLock { $0.contains("Ableton Live 99 Test.exe") } }
        #expect(!SpotTarget.abletonLive.isRunning)
    }
}
