import AppKit
import Testing
@testable import Soundiver

/// "Reset the pitch with each sound".
@MainActor @Suite struct PitchResetTests {
    @Test func goesBackToZeroOnlyWhenAsked() async throws {
        let scratch = try Scratch()
        for name in ["a", "b", "c"] { _ = try scratch.tone("Sounds/\(name).wav", frequencies: [440], seconds: 0.2) }
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        let saved = (model.resetsPitch, model.autoplays, model.settings.keepsLength)
        defer { (model.resetsPitch, model.autoplays, model.settings.keepsLength) = saved; model.player.stop() }
        model.autoplays = false
        model.addDatabase(scratch.url.appending(path: "Sounds"))
        for _ in 0..<300 where model.results.count != 3 || !model.scans.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        if let addition = model.soundAddition { model.dismiss(addition) }
        let files = try model.store.files(model.results).sorted { $0.name < $1.name }
        try #require(files.count == 3)

        model.resetsPitch = false
        model.select([files[0].id], showing: files[0])
        model.settings.semitones = 5
        model.settings.speedChange = SpeedChange(1.25)
        let speed = model.settings.speedChange
        model.select([files[1].id], showing: files[1])
        #expect(model.settings.semitones == 5 && model.settings.speedChange == speed)

        model.resetsPitch = true
        // The sound shown keeps its pitch until another one is chosen.
        model.select([files[1].id], showing: files[1])
        #expect(model.settings.semitones == 5)
        model.settings.keepsLength = true
        model.select([files[2].id], showing: files[2])
        #expect(model.settings.semitones == 0 && model.settings.speedChange == SpeedChange() && model.settings.keepsLength)

        // A tab gives its sound's back.
        model.settings.semitones = -3
        let tab = model.currentTabID
        model.openTab()
        model.select([files[0].id], showing: files[0])
        #expect(model.settings.semitones == 0)
        model.selectTab(tab)
        #expect(model.settings.semitones == -3)
    }
}
