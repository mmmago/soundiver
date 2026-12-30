import AppKit
import SwiftUI
import Testing
@testable import Soundiver

/// Which waveforms are drawn, what is in the library and where it is.
@MainActor @Suite struct DatabaseSettingsTests {
    private func wait(until condition: () throws -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<300 where try !condition() { try await Task.sleep(for: .milliseconds(20)) }
        try #require(try condition(), sourceLocation: sourceLocation)
    }

    private func library(_ scratch: borrowing Scratch) -> URL { scratch.url.appending(path: "Library.sqlite") }

    /// `count` sounds, whose waveforms aren't drawn.
    private func model(_ scratch: borrowing Scratch, count: Int = 4) async throws -> AppModel {
        for index in 0..<count { _ = try scratch.tone("Sounds/\(index).wav", frequencies: [440], seconds: 0.1) }
        let model = try AppModel(store: LibraryStore(location: library(scratch)))
        model.waveformDrawing = .selected
        model.autoplays = false
        model.addDatabase(scratch.url.appending(path: "Sounds"))
        try await wait { model.results.count == count && model.scans.isEmpty }
        return model
    }

    @Test func onlyTheSelectedSoundsAreDrawnUntilTheAppIsClosed() async throws {
        let autoplays = UserDefaults.standard.bool(forKey: "autoplays")
        defer { UserDefaults.standard.set(autoplays, forKey: "autoplays") }
        let scratch = try Scratch(), model = try await model(scratch)
        for index in 0..<4 { model.needsThumbnail(try #require(model.file(at: index))) }
        try await Task.sleep(for: .milliseconds(300))
        #expect(try model.store.pendingPeaksCount() == 4 && model.store.files(model.results).allSatisfy { $0.thumbnail == nil })
        model.select([model.results[1]], showing: model.file(at: 1))
        try await wait { model.file(at: 1)?.thumbnail != nil }
        #expect(model.file?.thumbnail != nil)
        #expect(try model.store.files(model.results).filter { $0.thumbnail != nil }.map(\.id) == [model.results[1]])
        // Not in the library itself: gone when it's opened again.
        #expect(try model.store.pendingPeaksCount() == 4)
        #expect(try LibraryStore(location: library(scratch)).files(model.results).allSatisfy { $0.thumbnail == nil })
        // Back to all of them, which are kept.
        model.waveformDrawing = .automatic
        try await wait { try model.store.pendingPeaksCount() == 0 }
        #expect(try LibraryStore(location: library(scratch)).files(model.results).allSatisfy { $0.thumbnail != nil })
    }

    /// A sound changed since it was drawn for this session has no waveform any more.
    @Test func sessionWaveformsFollowTheFile() async throws {
        let scratch = try Scratch(), model = try await model(scratch, count: 1), id = model.results[0]
        try model.store.saveSessionPeaks(Thumbnail(of: scratch.url.appending(path: "Sounds/0.wav")), for: id)
        #expect(try model.store.files([id])[0].thumbnail != nil)
        _ = try scratch.tone("Sounds/0.wav", frequencies: [440], seconds: 0.2)
        model.scan(model.databases[0].id)
        try await wait { model.scans.isEmpty }
        #expect(try model.store.files([id])[0].thumbnail == nil)
    }

    /// Files deleted before they were drawn, more than are asked for at once, neither hold up the others nor are tried for ever.
    @Test func missingFilesAreOnlyTriedOnce() async throws {
        let scratch = try Scratch(), model = try await model(scratch, count: 420), store = model.store
        let ids = model.results.sorted(), last = ids.suffix(5)
        for file in try store.files(ids.dropLast(5)) { try FileManager.default.removeItem(at: file.url) }
        let told = Counter()
        let queue = ThumbnailQueue(store: store) { _ in await told.add() }
        await queue.start(databases: model.databases.map(\.id))
        try await wait { try store.pendingPeaksCount() == 415 }
        #expect(try store.files(last).allSatisfy { $0.thumbnail != nil })
        try await Task.sleep(for: .milliseconds(300))
        #expect(await told.count == 5)
        #expect(await queue.isIdle)
        // Asked for by its row: not told, or the row would ask again.
        await queue.request(ids[0])
        try await Task.sleep(for: .milliseconds(200))
        #expect(await told.count == 5)
    }

    @Test func partsMakeTheWholeFile() async throws {
        let scratch = try Scratch(), model = try await model(scratch, count: 60)
        model.waveformDrawing = .automatic
        try await wait { try model.store.pendingPeaksCount() == 0 }
        let contents = try await LibraryContents.read(library(scratch))
        let onDisk = try LibraryLocation.files(of: library(scratch)).reduce(0) { $0 + (try FileManager.default.attributesOfItem(atPath: $1.path)[.size] as! NSNumber).int64Value }
        #expect(contents.total == onDisk)
        #expect(try #require(contents.sizes[.waveforms]) >= 60 * 404)
        #expect(contents.sizes[.sounds]! > 0 && contents.sizes[.search]! > 0)
        for (table, part) in [("files_search_data", LibraryPart.search), ("files", .sounds), ("files_name", .sounds), ("transcripts_search_idx", .transcripts), ("transcribed", .transcripts), ("features", .universe)] {
            #expect(LibraryPart(table: table) == part)
        }
    }

    // MARK: Folder

    /// In folders and preferences of its own, with a folder in place of the Trash.
    private func location(_ scratch: borrowing Scratch, _ defaults: UserDefaults) throws -> LibraryLocation {
        let trash = scratch.url.appending(path: "Trash"), standard = scratch.url.appending(path: "Standard", directoryHint: .isDirectory)
        for url in [trash, standard] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        return LibraryLocation(defaults: defaults, standardFolder: standard) { try FileManager.default.moveItem(at: $0, to: trash.appending(path: UUID().uuidString)) }
    }

    private func names(_ store: LibraryStore) throws -> [String] { try store.databases().map(\.name) }

    @Test func movesTheLibraryAndBack() throws {
        let scratch = try Scratch(), suite = "SoundiverTests-\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let location = try location(scratch, defaults), other = scratch.url.appending(path: "Other", directoryHint: .isDirectory)
        _ = try LibraryStore(location: location.file).addDatabase(name: "Rain", root: "/Rain")
        try location.checkCanHold(other)
        #expect(try FileManager.default.contentsOfDirectory(atPath: other.path).isEmpty)
        location.choose(other, moving: true)
        #expect(location.isStandard, "Not before the next launch")
        #expect(location.finishMove() == nil && !location.isStandard)
        try location.check()
        #expect(location.file.path == other.appending(path: "Library.sqlite").path)
        #expect(try names(LibraryStore(location: location.file)) == ["Rain"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: location.standardFolder.path).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.url.appending(path: "Trash").path).count == 1)
        location.choose(location.standardFolder, moving: true)
        #expect(location.finishMove() == nil && location.isStandard)
        #expect(try names(LibraryStore(location: location.file)) == ["Rain"])
    }

    @Test func neverGoesOverAnotherLibrary() throws {
        let scratch = try Scratch(), suite = "SoundiverTests-\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let location = try location(scratch, defaults), other = scratch.url.appending(path: "Other", directoryHint: .isDirectory)
        _ = try LibraryStore(location: location.file).addDatabase(name: "Rain", root: "/Rain")
        _ = try LibraryStore(location: other.appending(path: "Library.sqlite")).addDatabase(name: "Wind", root: "/Wind")
        #expect(location.hasLibrary(in: other) && !location.hasLibrary(in: location.standardFolder))
        location.choose(other, moving: true)
        #expect(location.finishMove() != nil && location.isStandard)
        #expect(try names(LibraryStore(location: location.file)) == ["Rain"])
        location.choose(other, moving: false)
        #expect(location.finishMove() == nil)
        #expect(try names(LibraryStore(location: location.file)) == ["Wind"])
        #expect(try names(LibraryStore(location: location.standardFolder.appending(path: "Library.sqlite"))) == ["Rain"])
    }

    /// While something else has it open, it stays. A disk that is away isn't replaced by an empty library.
    @Test func staysWhenItCannotGo() throws {
        let scratch = try Scratch(), suite = "SoundiverTests-\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let location = try location(scratch, defaults), other = scratch.url.appending(path: "Other", directoryHint: .isDirectory)
        try location.checkCanHold(other)
        do {
            let open = try LibraryStore(location: location.file)
            _ = try open.addDatabase(name: "Rain", root: "/Rain")
            location.choose(other, moving: true)
            #expect(location.finishMove() != nil && location.isStandard)
            #expect(try names(open) == ["Rain"])
        }
        location.choose(other, moving: true)
        #expect(location.finishMove() == nil)
        try FileManager.default.removeItem(at: other)
        #expect(throws: LibraryLocation.Problem.self) { try location.check() }
        location.useStandard()
        try location.check()
        #expect(throws: (any Error).self) { try location.checkCanHold(URL(filePath: "/System/Library")) }
    }

    /// TEST_RUNNER_DATABASE_PICTURE=<file.png>: the tab. TEST_RUNNER_DATABASE_LIBRARY=<file>: with a copy of that library.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DATABASE_PICTURE"] != nil)) func drawsTheTab() async throws {
        let environment = ProcessInfo.processInfo.environment, path = try #require(environment["DATABASE_PICTURE"]), scratch = try Scratch()
        if let source = environment["DATABASE_LIBRARY"] { try FileManager.default.copyItem(at: URL(filePath: source), to: library(scratch)) }
        let model = try AppModel(store: LibraryStore(location: library(scratch)))
        model.waveformDrawing = .selected
        model.settingsTab = .database
        let view = NSHostingView(rootView: DatabaseSettingsView(model: model).frame(width: 760, height: 480).buttonStyle(BarButtonStyle()))
        view.appearance = NSAppearance(named: .darkAqua)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderBack(nil)
        defer { window.close() }
        try await Task.sleep(for: .seconds(4))
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: URL(filePath: path))
    }
}

private actor Counter {
    private(set) var count = 0
    func add() { count += 1 }
}
