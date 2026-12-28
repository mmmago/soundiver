import AppKit
import AVFoundation

/// Sends sounds, with their settings applied, to the audio track selected in Cubase, from the cursor on: each file is put on the clipboard,
/// and Cubase pastes it. Only one track is known, the last selected: the channels that it doesn't have are left out, see `ChannelShortage`.
enum CubaseSpotter {
    /// What stands for Cubase and the clipboard in the tests.
    struct Surroundings: Sendable {
        /// nil: the real Cubase.
        var link: CubaseLink?
        var folder: URL
        /// nil: the clipboard.
        var pasteboard: NSPasteboard.Name?
        /// nil: that of the project.
        var sampleRate: Double?
        /// Cubase has waited too long: it may be asking something.
        var bringForward: @MainActor @Sendable () -> Void = { CubaseClient.app?.activate(from: .current) }
        /// How long until then, and until it's given up.
        var patience = Duration.seconds(3), limit = Duration.seconds(120)

        static var real: Self { Self(folder: SpottedFiles.folder) }
    }

    /// The selected track.
    @concurrent static func selectedTracks(in surroundings: Surroundings = .real) async throws -> [SpotTrack] {
        let cubase = try await connect(surroundings)
        return [try track(in: try await cubase.state())]
    }

    /// `sent` is told how many jobs are done. Returns the track that got them.
    @concurrent static func spot(_ jobs: [SpotJob], in surroundings: Surroundings = .real,
                                 sent: @Sendable (Int) async -> Void = { _ in }) async throws -> [SpotTrack] {
        let cubase = try await connect(surroundings)
        let start = try await cubase.state()
        let track = try track(in: start)
        guard let start, !start.playing else { throw CubaseError.playing }
        let projectRate = surroundings.sampleRate ?? CubaseSampleRate.current(of: CubaseClient.app?.processIdentifier)
        let clipboard = await BorrowedPasteboard(surroundings.pasteboard.map { NSPasteboard(name: $0) } ?? .general)
        do {
            // From the start of the first clip, in seconds.
            var position = 0.0
            for (index, job) in jobs.enumerated() {
                try Task.checkCancellation()
                let (url, length) = try await render(job, on: track, after: position, sampleRate: projectRate, in: surroundings.folder)
                position += length
                await clipboard.put(url)
                try await paste(in: cubase, length: length, surroundings)
                await sent(index + 1)
            }
            // Back to where it was: exactly, when only one clip is selected. The time shown can be rounded.
            if jobs.count == 1 { try await cubase.press(.selectionStart) } else { try await cubase.locate(start.time) }
        } catch {
            await clipboard.giveBack()
            throw error
        }
        await clipboard.giveBack()
        return [track]
    }

    /// Where a clip goes can't be told to Cubase, only right after the one before: the space between two is silence at the start of the second.
    private static func render(_ job: SpotJob, on track: SpotTrack, after position: Double, sampleRate: Double?, in folder: URL) async throws -> (URL, length: Double) {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = try AVAudioFile(forReading: job.file).processingFormat
        let channels = job.settings.channelCount(from: Int(source.channelCount))
        let kept = min(channels, track.channels)
        let layout = kept == channels && job.settings.spottedChannels.isEmpty ? job.settings.conversion.layout(from: Int(source.channelCount)) : nil
        let rate = sampleRate ?? source.sampleRate
        let silence = Int((max(0, (job.offset ?? 0) - position) * rate).rounded())
        let url = SpottedFiles.newFile(named: job.name, in: folder)
        do {
            let frames = try await Renderer.render(job.file, frames: job.frames, settings: job.settings,
                                                   to: [.init(url: url, sourceChannels: 0..<kept, channels: kept, speakers: layout?.waveMask ?? 0)],
                                                   as: .init(sampleRate: rate, encoding: .float32, silence: silence), description: job.description)
            return (url, Double(frames) / rate)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    /// Cubase doesn't say when a paste is done. The new clip is then selected, so the cursor goes to its end: once it has moved, the clip is there.
    /// While a window of Cubase asks something, or its settings are open, its commands wait until that is closed.
    private static func paste(in cubase: CubaseClient, length: Double, _ surroundings: Surroundings) async throws {
        guard let before = try await cubase.state()?.moves else { throw CubaseError.notPlaced }
        // So that it doesn't go to the end of what was selected before, if nothing is pasted.
        try await cubase.press(.selectNone)
        try await cubase.press(.paste)
        try await cubase.press(.selectionEnd)
        let start = ContinuousClock.now
        var wasBroughtForward = false, lastPress = start
        while true {
            try await Task.sleep(for: .milliseconds(30))
            if let state = try await cubase.state(), state.moves != before { return }
            let elapsed = ContinuousClock.now - start
            // Shorter than what the time shown can tell apart.
            if length < 0.05, elapsed > .seconds(1) { return }
            if elapsed > surroundings.limit { throw CubaseError.notPlaced }
            if elapsed > surroundings.patience, !wasBroughtForward {
                wasBroughtForward = true
                await surroundings.bringForward()
            }
            // A long file may only be there after that.
            if ContinuousClock.now - lastPress > .seconds(1) {
                lastPress = .now
                try await cubase.press(.selectionEnd)
            }
        }
    }

    /// Installs the script when Cubase doesn't answer, or answers with an older one.
    private static func connect(_ surroundings: Surroundings) async throws -> CubaseClient {
        do {
            return try await CubaseClient.connect(link: surroundings.link)
        } catch CubaseError.notConnected where surroundings.link == nil {
            throw CubaseError.notConnected(installed: try CubaseRemoteScript.install())
        } catch CubaseError.outdated where surroundings.link == nil {
            try CubaseRemoteScript.install()
            throw CubaseError.outdated
        }
    }

    private static func track(in state: CubaseClient.State?) throws -> SpotTrack {
        guard let state else { throw CubaseError.notConnected(installed: false) }
        guard !state.track.isEmpty, state.kind.isEmpty || state.kind == "AudioChannel" else { throw CubaseError.noTrack }
        return SpotTrack(name: state.track, id: state.track, channels: state.channels > 0 ? state.channels : 2)
    }
}
