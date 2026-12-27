import AppKit
import AVFoundation
import SwiftUI
import Testing
@testable import Soundiver

@Suite struct SoundOnsetTests {
    @MainActor private func wait(until condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        try #require(condition())
    }

    /// 10 ms before the first sample, whatever the length, and with or without the list's thumbnail.
    @Test(arguments: [(1.0, 24_000), (30.0, 960_123), (2.0, 95_000)]) func findsTheFirstSound(seconds: Double, onset: Int) async throws {
        let scratch = try Scratch()
        let url = try scratch.tone("a.wav", frequencies: [440, 440], seconds: seconds, onset: onset)
        for thumbnail in [nil, try Thumbnail(of: url)] {
            let frame = try await SoundOnset.frame(in: url, thumbnail: thumbnail)
            #expect((onset - 480...onset - 470).contains(frame), "\(frame)")
        }
    }

    @Test func leavesTheOthersAtTheirStart() async throws {
        let scratch = try Scratch()
        // At once, after less than 50 ms, and never.
        for (name, level, onset) in [("now", Float(0.25), 0), ("soon", 0.25, 2_000), ("silent", 0, 0)] {
            let url = try scratch.tone("\(name).wav", frequencies: [440], level: level, onset: onset)
            #expect(try await SoundOnset.frame(in: url, thumbnail: nil) == 0)
        }
    }

    /// A hiss 60 dB under the sound is silence, one 30 dB under it isn't. A quiet sound is judged by its own peak.
    @Test(arguments: [(Float(0.001), true), (0.03, false)]) func hissIsSilenceWhenItIsFarUnder(hiss: Float, isSilence: Bool) async throws {
        let scratch = try Scratch()
        for gain in [Float(1), 0.02] {
            let url = scratch.url.appending(path: "hiss-\(gain).wav")
            let writer = try WAVWriter(url: url, sampleRate: 48000, channels: 1, encoding: .float32, description: "")
            let buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: 48000, channels: 1), frameCapacity: 96_000)!
            buffer.frameLength = 96_000
            for i in 0..<96_000 { buffer.floatChannelData![0][i] = gain * (i < 48_000 ? hiss * (i % 2 == 0 ? 1 : -1) : Float(sin(Double(i) / 10))) }
            try writer.write(buffer)
            try writer.close()
            let frame = try await SoundOnset.frame(in: url, thumbnail: nil)
            #expect(isSilence ? (47_520...47_530).contains(frame) : frame == 0, "\(frame)")
        }
    }

    @MainActor @Test func selectedSoundsStartWhereTheyAreHeard() async throws {
        let scratch = try Scratch()
        _ = try scratch.tone("Sounds/a.wav", frequencies: [440], seconds: 10, level: 0.001, onset: 96_000)
        _ = try scratch.tone("Sounds/b.wav", frequencies: [440], seconds: 10, level: 0.001, onset: 144_000)
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        let saved = (model.skipsSilence, model.autoplays, model.player.volume)
        defer { (model.skipsSilence, model.autoplays) = (saved.0, saved.1); model.player.stop() }
        model.player.volume = 0
        model.addDatabase(scratch.url.appending(path: "Sounds"))
        try await wait { model.results.count == 2 && model.scans.isEmpty }
        if let addition = model.soundAddition { model.dismiss(addition) }
        let files = try model.store.files(model.results).sorted { $0.name < $1.name }
        model.autoplays = false
        // Off: from the very start.
        model.skipsSilence = false
        model.select([files[0].id], showing: files[0])
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.cursor == 0 && !model.player.isPlaying)
        // On, without and with "Auto-play".
        model.skipsSilence = true
        model.select([files[1].id], showing: files[1])
        try await wait { (143_520...143_530).contains(model.cursor) }
        #expect(!model.player.isPlaying)
        model.autoplays = true
        model.select([files[0].id], showing: files[0])
        try await wait { model.player.isPlaying }
        #expect((95_520...95_530).contains(model.cursor))
        // Return: from the very start all the same.
        model.playFromStart()
        #expect(model.cursor == 0 && model.player.isPlaying)
        model.player.stop()
    }

    /// ⇧Space, in the app's window: also without the setting. Space alone still plays from the playhead.
    @MainActor @Test func shiftSpacePlaysFromTheFirstSound() async throws {
        let scratch = try Scratch()
        _ = try scratch.tone("Sounds/a.wav", frequencies: [440], seconds: 10, level: 0.001, onset: 96_000)
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        let saved = (model.skipsSilence, model.autoplays)
        defer { (model.skipsSilence, model.autoplays) = saved; model.player.stop() }
        (model.skipsSilence, model.autoplays) = (false, false)
        model.addDatabase(scratch.url.appending(path: "Sounds"))
        try await wait { model.results.count == 1 && model.scans.isEmpty }
        if let addition = model.soundAddition { model.dismiss(addition) }
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView(model: model))
        window.orderBack(nil)
        defer { window.close() }
        try await wait { model.window.fileTable?.numberOfRows == 1 && model.window.fileTable?.window === window }
        let table = try #require(model.window.fileTable)
        window.makeFirstResponder(table)
        table.selectRowIndexes([0], byExtendingSelection: false)
        try await wait { model.activeAudioURL != nil }
        func space(_ flags: NSEvent.ModifierFlags) throws {
            NSApp.postEvent(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                          context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)), atStart: false)
        }
        try space([])
        try await wait { model.player.isPlaying }
        #expect(model.cursor == 0)
        try space(.shift)
        try await wait { (95_520...95_530).contains(model.cursor) }
        #expect(model.player.isPlaying)
        // With portions, from the first one, which is kept.
        model.player.stop()
        let portions = Portions([200_000..<300_000])
        model.portions = portions
        try space(.shift)
        try await wait { model.player.isPlaying }
        #expect(model.portions == portions)
    }
}
