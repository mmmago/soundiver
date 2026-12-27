import AppKit
import SwiftUI
import Testing
@testable import Soundiver

/// In folders and preferences of their own, with a folder in place of the Trash: never the user's files.
@MainActor @Suite struct SpottedFilesTests {
    @MainActor final class World {
        let folder: URL, list: URL, trash: URL, name = "SoundiverTests-\(UUID().uuidString)"
        let defaults: UserDefaults
        var running: Set<SpotTarget> = []

        init(_ scratch: URL) throws {
            (folder, list, trash) = (scratch.appending(path: "Spotted", directoryHint: .isDirectory), scratch.appending(path: "list.json"), scratch.appending(path: "Trash", directoryHint: .isDirectory))
            for url in [folder, trash] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
            defaults = UserDefaults(suiteName: name)!
        }

        func keeper() -> SpottedFilesKeeper {
            let trash = trash
            return SpottedFilesKeeper(list: list, defaults: defaults, standardFolder: folder, isRunning: { [unowned self] in running.contains($0) },
                                      discard: { try FileManager.default.moveItem(at: $0, to: trash.appending(path: $0.lastPathComponent)) })
        }

        func file(_ name: String, megabytes: Int = 1, in other: URL? = nil) throws -> URL {
            let url = (other ?? folder).appending(path: name)
            try Data(count: megabytes * 1_000_000).write(to: url)
            return url
        }

        func names(_ url: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: url.path).sorted() }
    }

    @Test func keepsThemByDefault() throws {
        let scratch = try Scratch(), world = try World(scratch.url)
        defer { world.defaults.removePersistentDomain(forName: world.name) }
        let old = try world.file("Before.wav"), keeper = world.keeper()
        keeper.add([try world.file("Rain.wav")], for: .reaper)
        #expect(keeper.usage == .init(count: 2, size: 2_000_000) && keeper.limit == 0 && keeper.keeps(.reaper))
        // Opened again, REAPER closed: they're all still there.
        let next = world.keeper()
        #expect(next.usage.count == 2 && FileManager.default.fileExists(atPath: old.path))
        #expect(try world.names(world.trash).isEmpty)
    }

    /// Only those sent once it was turned off, only once that DAW is closed, and only that DAW's.
    @Test func goOnceTheDAWIsClosed() throws {
        let scratch = try Scratch(), world = try World(scratch.url)
        defer { world.defaults.removePersistentDomain(forName: world.name) }
        world.running = [.reaper]
        let keeper = world.keeper()
        keeper.add([try world.file("Kept.wav")], for: .reaper)
        keeper.setKeeps(false, for: .reaper)
        keeper.add([try world.file("Gone.wav")], for: .reaper)
        keeper.add([try world.file("Live.wav")], for: .abletonLive)
        // Not Soundiver's.
        _ = try world.file("Mine.wav")
        #expect(world.keeper().usage.count == 3, "REAPER is open")
        world.running = []
        let next = world.keeper()
        #expect(!next.keeps(.reaper) && next.keeps(.abletonLive))
        #expect(try world.names(world.trash) == ["Gone.wav"])
        #expect(try world.names(world.folder) == ["Kept.wav", "Live.wav", "Mine.wav"])
    }

    @Test func keptAgainBeforeTheDAWIsClosed() throws {
        let scratch = try Scratch(), world = try World(scratch.url)
        defer { world.defaults.removePersistentDomain(forName: world.name) }
        world.running = [.logicPro]
        let keeper = world.keeper()
        keeper.setKeeps(false, for: .logicPro)
        keeper.add([try world.file("Rain.wav")], for: .logicPro)
        keeper.setKeeps(true, for: .logicPro)
        world.running = []
        #expect(world.keeper().usage.count == 1)
    }

    /// The oldest first, never those just sent nor what others put there.
    @Test func staysUnderTheLimit() throws {
        let scratch = try Scratch(), world = try World(scratch.url)
        defer { world.defaults.removePersistentDomain(forName: world.name) }
        let keeper = world.keeper()
        for name in ["1", "2", "3"] { keeper.add([try world.file("\(name).wav", megabytes: 2)], for: .reaper) }
        _ = try world.file("Mine.wav", megabytes: 9)
        #expect(keeper.excess(over: 5_000_000) == .init(count: 1, size: 2_000_000))
        keeper.setLimit(5_000_000)
        #expect(try world.names(world.trash) == ["1.wav"])
        keeper.add([try world.file("4.wav", megabytes: 2), try world.file("5.wav", megabytes: 2)], for: .premierePro)
        #expect(try world.names(world.trash) == ["1.wav", "2.wav", "3.wav"])
        // More than the limit by themselves: they were only just sent.
        keeper.add([try world.file("6.wav", megabytes: 7)], for: .reaper)
        #expect(try world.names(world.folder) == ["6.wav", "Mine.wav"])
        #expect(keeper.usage == .init(count: 1, size: 7_000_000))
        #expect(world.keeper().limit == 5_000_000)
    }

    /// Another file under the name of one of ours isn't ours.
    @Test func leavesAFileThatTookThePlaceOfAnother() throws {
        let scratch = try Scratch(), world = try World(scratch.url)
        defer { world.defaults.removePersistentDomain(forName: world.name) }
        let keeper = world.keeper(), url = try world.file("Rain.wav")
        keeper.add([url], for: .reaper)
        let other = try world.file("Other.wav", megabytes: 3)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: other, options: .usingNewMetadataOnly)
        keeper.setLimit(1)
        #expect(try world.names(world.trash).isEmpty && world.names(world.folder) == ["Rain.wav"])
        #expect(keeper.usage.count == 0)
    }

    /// Those already sent stay where sessions look for them, and the limit is that of the folder.
    @Test func anotherFolder() throws {
        let scratch = try Scratch(), world = try World(scratch.url)
        defer { world.defaults.removePersistentDomain(forName: world.name) }
        let keeper = world.keeper(), project = scratch.url.appending(path: "Project", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        keeper.add([try world.file("a.wav")], for: .reaper)
        #expect(keeper.isFolderStandard)
        keeper.choose(project)
        #expect(!keeper.isFolderStandard && keeper.usage.count == 0)
        #expect(SpottedFiles.folder(in: world.defaults, standard: world.folder).path == project.path)
        keeper.add([try world.file("b.wav", in: project)], for: .reaper)
        keeper.setLimit(1)
        #expect(keeper.usage.count == 1)
        #expect(try world.names(world.trash).isEmpty && world.names(world.folder) == ["a.wav"])
        // While its disk isn't there: the standard one.
        try FileManager.default.removeItem(at: project)
        #expect(SpottedFiles.folder(in: world.defaults, standard: world.folder).path == world.folder.path)
        #expect(world.keeper().isFolderStandard)
    }

    /// The spotters' files are heard of where they're named, in whatever task they are.
    @Test func journalHearsOfNewFiles() async throws {
        let scratch = try Scratch(), url = scratch.url, journal = SpottedFilesJournal()
        try await SpottedFilesJournal.$current.withValue(journal) { try await Self.make(in: url) }
        _ = SpottedFiles.newFile(named: "Unheard", in: url)
        #expect(journal.urls.map(\.lastPathComponent) == ["Rain.wav", "Rain 2.wav"])
    }

    @concurrent private static func make(in folder: URL) async throws {
        try Data().write(to: SpottedFiles.newFile(named: "Rain", in: folder))
        _ = SpottedFiles.newFile(named: "Rain", in: folder)
    }

    /// TEST_RUNNER_SPOTTED_PICTURE=<file.png>: the section for Pro Tools, then for REAPER, over the "Player" tab.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SPOTTED_PICTURE"] != nil)) func drawsTheSettings() async throws {
        let scratch = try Scratch(), world = try World(scratch.url)
        defer { world.defaults.removePersistentDomain(forName: world.name) }
        let keeper = world.keeper(), model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        keeper.add([try world.file("Rain.wav", megabytes: 12)], for: .reaper)
        keeper.setLimit(5 * SpottedFilesKeeper.gigabyte)
        let view = NSHostingView(rootView: VStack(spacing: 0) {
            ForEach([SpotTarget.proTools, .reaper]) { target in Form { SpottedFilesSection(target: target, keeper: keeper) }.formStyle(.grouped).frame(height: 330) }
            PlayerSettingsView(model: model).frame(height: 330)
        }.buttonStyle(BarButtonStyle()).frame(width: 760))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 990), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = view
        window.orderBack(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(500))
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: picture)
        try picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: ProcessInfo.processInfo.environment["SPOTTED_PICTURE"]!))
    }

    @Test func knowsTheApps() {
        #expect(SpotTarget.premierePro.isApp("com.adobe.PremierePro.26") && SpotTarget.reaper.isApp("com.cockos.reaper") && !SpotTarget.reaper.isApp("com.ableton.live"))
        #expect(SpotTarget.allCases.filter { !$0.usesSpottedFiles } == [.proTools])
    }
}
