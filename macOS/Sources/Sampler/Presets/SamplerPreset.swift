import Foundation

/// The whole sampler as it's set, without any sound: its tracks as they are in the mixer, their effects, the master, the room and the keyboard. A file of its own, to keep or to share.
struct SamplerPreset: Codable, Equatable, Sendable {
    /// A track, by its place in the mixer, or the master.
    struct Strip: Codable, Equatable, Sendable {
        /// nil: it had no sound. Only its fader, its pan, its effects and its place in the room are set.
        var settings: SamplerTrackSettings?
        var volume = ListeningVolume.unity
        var pan = 0.0
        /// Where it is in the room (`SurroundSourceID.Side`). None for the master.
        var sources: [SurroundSource] = []
        var effects: [Effect] = []

        init() {}

        // An empty one is said, not left out: see `decode`.
        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(settings, forKey: .settings)
            try container.encode(volume, forKey: .volume)
            try container.encode(pan, forKey: .pan)
            try container.encode(sources, forKey: .sources)
            try container.encode(effects, forKey: .effects)
        }
    }

    struct Effect: Codable, Equatable, Sendable {
        /// What the modulations call it.
        var id: UUID
        var state: EffectState
        /// Where its settings that were being moved go back to: its state has them wherever they were.
        var resting: [Resting] = []

        struct Resting: Codable, Equatable, Sendable { var parameter: UInt64, value: Double }
    }

    struct Keyboard: Codable, Equatable, Sendable {
        var velocityCurve = VelocityCurve()
        var keyVelocity = 127.0
        var transposition = 0.0
        var holdsNotes = false
        var usesPedal = true
        var playsAllTracks = true
        var baseNote = SamplerRenderer.rootNote
    }

    /// Files of a later one aren't read.
    static let latestVersion = 1
    var version = Self.latestVersion
    /// nil: nothing was there, what the sampler has at that place is left as it is.
    var strips: [Strip?] = Array(repeating: nil, count: SamplerRenderer.trackCount)
    var master = Strip()
    /// The speakers.
    var format = ChannelFormat.stereo
    /// They're those that the sounds need, whatever `format` says. nil in the files from before: only stereo wasn't chosen.
    var isFormatAutomatic: Bool?
    var keyboard = Keyboard()

    // MARK: File

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.nonConformingFloatEncodingStrategy = Self.infinity
        return try encoder.encode(movingHome { path, home in path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path })
    }

    /// Never in a file that was saved here: refused.
    private static let notANumber = "#nan"
    private static let infinity = JSONEncoder.NonConformingFloatEncodingStrategy.convertToString(positiveInfinity: "infinity", negativeInfinity: "-infinity", nan: notANumber)

    /// A setting that isn't in the file, because it didn't exist yet, is as it is at first.
    static func decode(_ data: Data) throws -> SamplerPreset {
        struct Version: Decodable { let version: Int }
        guard let version = try? JSONDecoder().decode(Version.self, from: data).version, let file = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw SamplerPresetError.notAPreset }
        guard data.range(of: Data(notANumber.utf8)) == nil else { throw SamplerPresetError.notAPreset }
        guard version <= latestVersion else { throw SamplerPresetError.tooRecent }
        var strip = Strip(), first = SamplerPreset()
        strip.settings = SamplerTrackSettings()
        strip.sources = SurroundSourceID.Side.allCases.map(SurroundSource.init)
        first.strips = Array(repeating: strip, count: SamplerRenderer.trackCount)
        first.master.settings = SamplerTrackSettings()
        let whole = merge(file, over: try JSONSerialization.jsonObject(with: first.encoded()))
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "infinity", negativeInfinity: "-infinity", nan: notANumber)
        do {
            return try decoder.decode(SamplerPreset.self, from: JSONSerialization.data(withJSONObject: whole)).limited().movingHome { path, home in path.hasPrefix("~/") ? home + path.dropFirst() : path }
        } catch is DecodingError {
            throw SamplerPresetError.notAPreset
        }
    }

    private static func merge(_ new: Any, over old: Any) -> Any {
        if let new = new as? [String: Any], let old = old as? [String: Any] { return old.merging(new) { merge($1, over: $0) } }
        if let new = new as? [Any], let old = old as? [Any] { return new.enumerated().map { $0.offset < old.count ? merge($0.element, over: old[$0.offset]) : $0.element } }
        return new
    }

    /// The plugins of the user's own folder are elsewhere on another Mac, and its name is nobody's business.
    private func movingHome(_ move: (String, String) -> String) -> SamplerPreset {
        let home = FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false).trimmingSuffix("/")
        func moved(_ strip: Strip) -> Strip {
            var strip = strip
            for index in strip.effects.indices {
                let state = strip.effects[index].state
                guard case .vst3(let path, let classID) = state.plugin.kind else { continue }
                let plugin = EffectPlugin(kind: .vst3(path: move(path, home), classID: classID), name: state.plugin.name, manufacturer: state.plugin.manufacturer, category: state.plugin.category)
                strip.effects[index].state = EffectState(plugin: plugin, isBypassed: state.isBypassed, state: state.state)
            }
            return strip
        }
        var result = self
        result.strips = strips.map { $0.map(moved) }
        result.master = moved(master)
        return result
    }

    private func limited() -> SamplerPreset {
        func limited(_ strip: Strip, isMaster: Bool = false) -> Strip {
            var strip = strip
            strip.settings = strip.settings?.limited()
            strip.volume = strip.volume.clamped(0, 1)
            strip.pan = strip.pan.clamped(-1, 1)
            strip.sources = isMaster ? [] : SurroundSourceID.Side.allCases.map { side in strip.sources.indices.contains(side.rawValue) ? strip.sources[side.rawValue].limited(side) : SurroundSource(side) }
            return strip
        }
        var result = self
        result.strips = (0..<SamplerRenderer.trackCount).map { strips.indices.contains($0) ? strips[$0].map { limited($0) } : nil }
        result.master = limited(master, isMaster: true)
        if !SurroundLayout.formats.contains(format) { result.format = .stereo }
        result.keyboard.keyVelocity = keyboard.keyVelocity.clamped(SamplerModel.velocities.lowerBound, SamplerModel.velocities.upperBound)
        result.keyboard.transposition = keyboard.transposition.clamped(SamplerModel.transpositions.lowerBound, SamplerModel.transpositions.upperBound).rounded()
        result.keyboard.baseNote = keyboard.baseNote.clamped(PianoLayout.notes.lowerBound, PianoLayout.notes.upperBound - PianoLayout.span)
        result.keyboard.velocityCurve = VelocityCurve(low: keyboard.velocityCurve.low.clamped(0, 1), high: keyboard.velocityCurve.high.clamped(0, 1),
                                                      bend: keyboard.velocityCurve.bend.clamped(-Envelope.sharpestBend, Envelope.sharpestBend))
        return result
    }
}

private extension String {
    func trimmingSuffix(_ suffix: String) -> String { hasSuffix(suffix) ? String(dropLast(suffix.count)) : self }
}
