import AppKit
import SwiftUI
import Testing
@testable import Soundiver

@MainActor @Suite struct ExcludedFoldersTests {
    private func wait(until condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        try #require(condition())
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

    private func folder(_ path: String, in model: AppModel) throws -> SoundFolder {
        let parent = path.split(separator: "/").dropLast().joined(separator: "/")
        return try #require(model.subfolders(database: model.databases[0].id, path: parent).first { $0.path == path })
    }

    @Test func leavesAFolderOutThenBringsItBack() async throws {
        let scratch = try Scratch(), model = try await model(scratch), id = model.databases[0].id
        // Those left out don't wait for a category any more.
        #expect(model.soundAddition?.fileIDs.count == 6)
        let doors = try folder("Doors", in: model)
        model.scope = .folder(database: id, path: "Doors/Old")
        model.exclude(doors)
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
        model.exclude(try folder("Doors/Old", in: model))
        try await wait { model.databases[0].excluded.paths == ["Doors/Old"] }
        #expect(try names(model) == "acdef")
        model.exclude(try folder("Doors", in: model))
        try await wait { model.databases[0].excluded.paths == ["Doors"] }
        model.exclude(try folder("Rain/Roof", in: model))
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
        model.exclude(SoundFolder(id: 0, databaseID: id, name: "Out", path: "Out", hasChildren: false))
        try await wait { model.scans.isEmpty && model.databases[0].indexed != nil && model.databases[0].excluded.paths == ["Out"] }
        try await wait { model.databases[0].fileCount == 225 }
        #expect(try model.subfolders(database: id, path: "").map(\.name) == ["In"])
    }

    @Test func sheetPicture() async throws {
        let scratch = try Scratch(), model = try await model(scratch)
        model.exclude(try folder("Doors", in: model))
        try await wait { !model.databases[0].excluded.isEmpty }
        let renderer = ImageRenderer(content: ExcludedFoldersSheet(model: model, database: model.databases[0]).background(.background))
        let picture = try #require(renderer.nsImage)
        #expect(picture.size.width == 420)
    }
}
