import SoundiverKit
import Synchronization
import Testing
import WinSDK
@testable import Soundiver

/// The kit's audio engine, on Windows' own output.
@Suite struct AudioOutputTests {
    /// The output holds the engine while it asks for sound: let go of meanwhile, the engine ends on the thread of the sound, which can't wait for itself.
    @Test func endsOnItsOwnThread() async throws {
        let isAsked = Atomic<Bool>(false), isLetGo = Atomic<Bool>(false)
        weak var kept: AVAudioEngine?
        do {
            let engine = AVAudioEngine(), format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
            let source = AVAudioSourceNode(format: format) { _, _, _, _ in
                isAsked.store(true, ordering: .releasing)
                while !isLetGo.load(ordering: .acquiring) { Sleep(1) }
                return noErr
            }
            engine.attach(source)
            engine.connect(source, to: engine.mainMixerNode, format: format)
            try engine.start()
            kept = engine
            while !isAsked.load(ordering: .acquiring) { Sleep(1) }
        }
        #expect(kept != nil)
        isLetGo.store(true, ordering: .releasing)
        try await Task.sleep(for: .milliseconds(300))
        #expect(kept == nil)
    }
}
