import AppKit
import SwiftUI
import Testing
@testable import Soundiver

@MainActor @Suite struct FileColumnTests {
    private func wait(until condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
        try #require(condition())
    }

    /// Three sounds, whose files say their scene, their take and when they were recorded.
    private func addTakes(to scratch: borrowing Scratch) throws {
        for (name, scene, take, seconds) in [("Acme/Doors/b.wav", "12A", "10", 3600.0), ("Acme/Doors/a.wav", "12B", "9", 7200.5), ("c.wav", "", "", 0)] {
            let url = try scratch.tone("Sounds/" + name, frequencies: [440], seconds: 0.05)
            guard !scene.isEmpty else { continue }
            var bext = Data(count: 602)
            withUnsafeBytes(of: UInt64(seconds * 48000).littleEndian) { bext.replaceSubrange(338..<346, with: $0) }
            try append(chunk: "bext", bext, to: url)
            try append(chunk: "iXML", Data("<BWFXML><SCENE>\(scene)</SCENE><TAKE>\(take)</TAKE><SPEED><TIMECODE_RATE>25/1</TIMECODE_RATE><TIMECODE_FLAG>NDF</TIMECODE_FLAG></SPEED></BWFXML>".utf8), to: url)
        }
    }

    @Test func everyColumnIsInOneGroupAndSaysSomething() {
        #expect(FileColumnGroup.allCases.flatMap(\.columns).sorted { $0.rawValue < $1.rawValue } == FileColumn.allCases.sorted { $0.rawValue < $1.rawValue })
        for column in FileColumn.allCases where !FileColumn.standard.contains(column) { #expect(column.field != nil && !column.title.isEmpty, "\(column)") }
        // An order without a column could never be shown.
        for sort in FileSort.allCases where sort != .marked { #expect(FileColumn(rawValue: sort.rawValue)?.sort == sort, "\(sort)") }
        #expect(FileColumn.allCases.filter { $0.sort == nil } == [.waveform, .peak])
    }

    @Test func choicesKeepTheNamesAndTheMarksFirst() {
        var choices = FileColumnChoices()
        #expect(choices.shown == FileColumn.standard && choices.isShown(FileColumnPreset.builtIn[0]))
        choices.set(.timecode, shown: true)
        #expect(choices.shown.suffix(2) == [.timecode, .description])
        choices.set(.description, shown: false)
        choices.set(.scene, shown: true)
        #expect(choices.shown.suffix(2) == [.timecode, .scene])
        choices.set(.name, shown: false)
        choices.reorder([.scene, .waveform, .scene, .mark])
        #expect(choices.shown == [.mark, .name, .scene, .waveform])
        // The user's presets: replaced under the same name, never in place of those of the app.
        choices.savePreset(as: " Mine ")
        choices.show(FileColumnPreset.builtIn[1])
        choices.savePreset(as: "mine")
        choices.savePreset(as: "standard")
        #expect(choices.presets == [FileColumnPreset(name: "mine", columns: FileColumnPreset.builtIn[1].columns)])
        for preset in FileColumnPreset.builtIn {
            choices.show(preset)
            #expect(choices.shown == preset.columns && choices.isShown(preset))
        }
    }

    @Test func choicesAreSaved() throws {
        let name = "FileColumnTests-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(FileColumnChoices.load(from: defaults) == FileColumnChoices())
        var choices = FileColumnChoices(shown: [.name, .timecode, .library])
        choices.savePreset(as: "Mine")
        choices.save(to: defaults)
        #expect(FileColumnChoices.load(from: defaults) == choices)
        // One of a later version is left out.
        defaults.set(["name", "hologram", "take"], forKey: "fileColumns")
        #expect(FileColumnChoices.load(from: defaults).shown == [.name, .take])
        FileColumnChoices.saveWidth(140, of: .take, in: defaults)
        #expect(FileColumnChoices.width(of: .take, in: defaults) == 140 && FileColumnChoices.width(of: .name, in: defaults) == FileColumn.name.width.ideal)
    }

    /// The layout that AppKit saved until 1.0: its order, its widths and its sort are read, and it stays there.
    @Test func readsTheLayoutSavedByAppKit() async throws {
        let name = "FileColumnTests-\(UUID().uuidString)", defaults = UserDefaults.standard
        func saved() -> [String] { defaults.dictionaryRepresentation().keys.filter { $0.hasSuffix(name) } }
        defer { for key in saved() { defaults.removeObject(forKey: key) } }
        #expect(FileColumnChoices.autosaved(as: name) == nil)
        let table = NSTableView()
        for column in FileColumn.standard.map(\.rawValue) + ["panel"] {
            let tableColumn = NSTableColumn(identifier: .init(column))
            tableColumn.sortDescriptorPrototype = NSSortDescriptor(key: column, ascending: true)
            table.addTableColumn(tableColumn)
        }
        table.autosaveName = name
        table.autosaveTableColumns = true
        table.moveColumn(3, toColumn: 1)
        table.tableColumns[2].width = 333
        table.sortDescriptors = [NSSortDescriptor(key: "description", ascending: false), NSSortDescriptor(key: "name", ascending: true)]
        try await wait { saved().contains { $0.contains("Sort") } }
        for _ in 0..<2 {
            let former = try #require(FileColumnChoices.autosaved(as: name))
            #expect(former.columns.map(\.column) == [.mark, .duration, .name, .waveform, .channels, .sampleRate, .description] && former.columns[2].width == 333)
            #expect(former.sort == .description && !former.ascending)
        }
    }

    /// What is only in the files is read once a column needs it, kept, and sorted by.
    @Test func columnsReadTheFiles() async throws {
        let scratch = try Scratch()
        try addTakes(to: scratch)
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        model.fileColumns = FileColumnChoices()
        model.addDatabase(scratch.url.appending(path: "Sounds"))
        try await wait { model.results.count == 3 && model.scans.isEmpty }
        func files() throws -> [SoundFile] { try model.store.files(model.results) }
        try await Task.sleep(for: .milliseconds(300))
        #expect(try files().allSatisfy { $0.details == nil })
        model.fileColumns.set(.timecode, shown: true)
        try await wait { (try? files().allSatisfy { $0.details != nil }) == true }
        let first = try #require(try files().first { $0.name == "b.wav" }), last = try #require(try files().first { $0.name == "c.wav" })
        #expect(model.text(of: .timecode, for: first) == "01:00:00:00" && model.text(of: .scene, for: first) == "12A" && model.text(of: .take, for: first) == "10")
        #expect(model.text(of: .manufacturer, for: first) == "Acme" && model.text(of: .library, for: first) == "Doors" && model.text(of: .database, for: first) == "Sounds")
        #expect(model.text(of: .timecode, for: last).isEmpty && !model.text(of: .created, for: last).isEmpty && !model.text(of: .fileSize, for: last).isEmpty)
        // Takes are numbers, and what has none comes last, whichever the way.
        for (sort, ascending, names) in [(FileSort.take, true, ["a.wav", "b.wav", "c.wav"]), (.take, false, ["b.wav", "a.wav", "c.wav"]), (.timecode, true, ["b.wav", "a.wav", "c.wav"]),
                                         (.library, false, ["a.wav", "b.wav", "c.wav"])] {
            model.sort(by: sort, ascending: ascending)
            try await wait { (try? files().map(\.name)) == names }
        }
        // Every order is one that the library knows.
        for sort in FileSort.allCases { #expect(try await model.store.search("", in: .all, sort: sort, ascending: true).count == 3, "\(sort)") }
    }

    /// The table has the columns chosen, in their order, and a column dragged there is told to the model. TEST_RUNNER_COLUMNS_PICTURE=<file.png> draws the window.
    @Test func tableFollowsTheChoices() async throws {
        let scratch = try Scratch()
        try addTakes(to: scratch)
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        model.fileColumns = FileColumnChoices()
        model.addDatabase(scratch.url.appending(path: "Sounds"))
        try await wait { model.results.count == 3 && model.scans.isEmpty }
        if let addition = model.soundAddition { model.dismiss(addition) }
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 760), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = NSHostingView(rootView: ContentView(model: model))
        window.orderBack(nil)
        defer { window.close() }
        try await wait { model.window.fileTable?.numberOfRows == 3 && model.window.fileTable?.window === window }
        let table = try #require(model.window.fileTable)
        var shown: [FileColumn] { table.tableColumns.compactMap { FileColumn(rawValue: $0.identifier.rawValue) } }
        #expect(shown == FileColumn.standard && table.tableColumns.last?.identifier == FileTable.panelColumn)
        for preset in FileColumnPreset.builtIn + [FileColumnPreset(name: "Mine", columns: [.name, .path, .waveform, .timecode])] + FileColumnPreset.builtIn.prefix(3) {
            model.fileColumns.show(preset)
            try await wait { shown == model.fileColumns.shown }
            #expect(table.tableColumns.last?.identifier == FileTable.panelColumn && table.sortDescriptors.first?.key == "name")
        }
        // Field recording: the takes are read, and shown.
        let take = table.column(withIdentifier: .init(FileColumn.take.rawValue)), row = try #require(model.results.indices.first { model.file(at: $0)?.name == "b.wav" })
        try await wait { (table.view(atColumn: take, row: row, makeIfNecessary: true) as? NSTableCellView)?.textField?.stringValue == "10" }
        table.moveColumn(take, toColumn: 2)
        #expect(model.fileColumns.shown[2] == .take)
        #expect(FileColumn.allCases.allSatisfy { !model.fileColumns.isShown($0) || shown.contains($0) })
        table.selectRowIndexes([row], byExtendingSelection: false)
        try await wait { model.activeAudioURL != nil && model.waveform != nil }
        if let path = ProcessInfo.processInfo.environment["COLUMNS_PICTURE"] {
            try await Task.sleep(for: .seconds(1))
            try draw(try #require(window.contentView), path)
            let menu = NSHostingView(rootView: FileColumnsMenu(model: model).tint(model.effectiveAccentColor.color).background(Color(nsColor: .windowBackgroundColor)))
            window.contentView = menu
            window.setContentSize(menu.fittingSize)
            try await Task.sleep(for: .milliseconds(500))
            try draw(menu, path + ".menu.png")
        }
    }

    private func draw(_ view: NSView, _ path: String) throws {
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: picture)
        try picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
    }
}

@MainActor @Suite struct WaveformZoomTests {
    @Test func zoomGoesByOctavesAndKeepsItsPlace() {
        #expect(WaveformZoom().isNormal && WaveformZoom().text == "100%" && WaveformZoom().position == 0)
        #expect(WaveformZoom(position: 1).text == "3200%" && WaveformZoom(position: -1).text == "25%")
        #expect(WaveformZoom(position: 0.2).text == "200%" && WaveformZoom(1000) == WaveformZoom(position: 1))
        for step in -20...20 {
            let zoom = WaveformZoom(position: Double(step) / 20)
            #expect(WaveformZoom(position: zoom.position) == zoom)
        }
    }

    /// Only the waveform is drawn higher: what is heard and spotted stays, and the next sound is seen as it is.
    @Test func zoomIsOnlyForTheSoundShown() async throws {
        let scratch = try Scratch()
        for name in ["a.wav", "b.wav"] { _ = try scratch.tone("Sounds/" + name, frequencies: [440], seconds: 0.05) }
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        let autoplays = model.autoplays
        defer { model.autoplays = autoplays }
        model.autoplays = false
        model.addDatabase(scratch.url.appending(path: "Sounds"))
        for _ in 0..<200 where model.results.count != 2 || !model.scans.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        model.select([model.results[0]], showing: model.file(at: 0))
        let settings = model.settings
        model.waveformZoom = WaveformZoom(4)
        #expect(model.settings == settings && !model.clips)
        model.select([model.results[1]], showing: model.file(at: 1))
        #expect(model.waveformZoom.isNormal)
    }

    /// ⌘-drag on the gain fader, in the window: the waveform is higher, the gain stays, and there's nothing to undo. TEST_RUNNER_ZOOM_PICTURE=<file.png> draws it.
    @Test func commandOnTheGainFaderZooms() async throws {
        let scratch = try Scratch()
        _ = try scratch.tone("Sounds/a.wav", frequencies: [440, 220], seconds: 0.05, level: 0.1)
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        let saved = (model.autoplays, model.showsLines)
        defer { (model.autoplays, model.showsLines) = saved }
        (model.autoplays, model.showsLines) = (false, true)
        model.addDatabase(scratch.url.appending(path: "Sounds"))
        func wait(until condition: () -> Bool) async throws {
            for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
            try #require(condition())
        }
        try await wait { model.results.count == 1 && model.scans.isEmpty }
        if let addition = model.soundAddition { model.dismiss(addition) }
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = NSHostingView(rootView: ContentView(model: model))
        window.orderBack(nil)
        defer { window.close() }
        model.select(model.results, showing: model.file(at: 0))
        try await wait { model.waveform != nil }
        func sliders(in view: NSView) -> [ResettableNSSlider] { (view as? ResettableNSSlider).map { [$0] } ?? view.subviews.flatMap(sliders) }
        let content = try #require(window.contentView)
        try await wait { sliders(in: content).contains { $0.accessibilityLabel() == "Gain" } }
        let slider = try #require(sliders(in: content).first { $0.accessibilityLabel() == "Gain" })
        try await Task.sleep(for: .milliseconds(300))
        func event(_ type: NSEvent.EventType, _ y: CGFloat) throws -> NSEvent {
            let middle = slider.convert(NSPoint(x: slider.bounds.midX, y: slider.bounds.midY), to: nil)
            return try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: middle.x, y: middle.y + y), modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        NSApp.postEvent(try event(.leftMouseDragged, 25), atStart: false)
        NSApp.postEvent(try event(.leftMouseUp, 25), atStart: false)
        slider.mouseDown(with: try event(.leftMouseDown, 0))
        #expect(model.waveformZoom.amount > 1.5 && model.settings.gain == 0 && !model.clips && !model.undoEdit())
        if let path = ProcessInfo.processInfo.environment["ZOOM_PICTURE"] {
            try await Task.sleep(for: .milliseconds(500))
            let picture = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: picture)
            try picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
        }
    }
}
