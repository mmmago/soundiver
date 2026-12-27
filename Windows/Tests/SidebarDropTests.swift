import SoundiverKit
import SwiftUI
import Testing
@testable import Soundiver

/// As the Mac's, with files dropped as Windows says it.
@MainActor @Suite struct SidebarDropTests {
    private func wait(until condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(25)) }
        try #require(condition())
    }

    @Test func onlyFoldersAreAdded() async throws {
        let scratch = try Scratch()
        let sound = try scratch.tone("One/a.wav", frequencies: [440], seconds: 0.1)
        _ = try scratch.tone("Two/b.wav", frequencies: [440], seconds: 0.1)
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        #expect(!model.addDatabases([sound, scratch.url.appending(path: "Nowhere")]))
        #expect(model.databases.isEmpty)
        #expect(model.addDatabases([sound, scratch.url.appending(path: "One"), scratch.url.appending(path: "Two")]))
        try await wait { model.scans.isEmpty && model.databases.map(\.fileCount) == [1, 1] }
        #expect(model.databases.map(\.name) == ["One", "Two"])
    }

    /// Anywhere on the sidebar: over its list, or its button. The clicks go through what takes them.
    @Test(arguments: [0.5, 0.95]) func takesAFolder(height: Double) async throws {
        let scratch = try Scratch()
        _ = try scratch.tone("One/a.wav", frequencies: [440], seconds: 0.1)
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 267, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SidebarView(model: model).frame(width: 267))
        window.orderBack(nil)
        defer { window.close() }
        try await wait { window.frame(of: "Local sounds") != nil }
        let point = NSPoint(x: 130, y: 700 * (1 - height))
        #expect(!(window.view(at: point) is FolderDropNSView))
        #expect(!window.drop([scratch.url.appending(path: "One/a.wav")], at: point))
        #expect(window.drop([scratch.url.appending(path: "One")], at: point))
        try await wait { model.databases.map(\.name) == ["One"] && model.scans.isEmpty }
    }
}
