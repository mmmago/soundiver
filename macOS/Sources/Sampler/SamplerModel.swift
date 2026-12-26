import Foundation
import Observation

/// The sampler: 8 tracks, each with a sound sent from the main window, played together or alone from the small piano of its window,
/// and the master they all go through.
/// Nothing is kept from one launch to the next but how the keyboard is set, what plays it, and what is folded.
@MainActor @Observable
final class SamplerModel {
    /// More than there are tracks: enough to see that they don't all fit.
    static let mostSounds = SamplerRenderer.trackCount + 1

    /// What shows how an LFO or a modulation is set reads it with `lfo`, `lfoRate`, `range` or `modulation` instead: turning its knob or moving its range doesn't
    /// tell those who read the tracks, nearly the whole window, or what the LFOs move would stutter meanwhile.
    private(set) var tracks: [SamplerTrack] {
        get {
            access(keyPath: \.tracks)
            return storedTracks
        }
        set {
            let old = storedTracks
            guard newValue != old else { return }
            guard zip(old, newValue).allSatisfy({ $0.isSameButForAmounts(as: $1) }) else {
                withMutation(keyPath: \.tracks) {
                    withMutation(keyPath: \.lfoRates) { withMutation(keyPath: \.ranges) { withMutation(keyPath: \.modulationAmounts) { storedTracks = newValue } } }
                }
                return follow(newValue)
            }
            /// Only told when it changes.
            func change<Settings: Equatable>(_ told: KeyPath<SamplerModel, Settings>, _ settings: (SamplerTrack) -> Settings, _ mutation: () -> Void) {
                if zip(old, newValue).allSatisfy({ settings($0) == settings($1) }) { mutation() } else { withMutation(keyPath: told, mutation) }
            }
            change(\.lfoRates, { $0.lfos.map(\.rate) }) {
                change(\.ranges, { $0.lfos.map(\.range) + $0.envs.map(\.range) }) {
                    change(\.modulationAmounts, \.modulations) { storedTracks = newValue }
                }
            }
            follow(newValue)
        }
    }
    /// They have changed.
    private func follow(_ tracks: [SamplerTrack]) {
        // In a DAW, those of the track it's on.
        surround.need(player.host.map { SamplerHost.format(for: $0.currentSpeakers) } ?? SurroundLayout.format(for: tracks.compactMap(\.sample)))
        motion.setTracks(tracks, master: master, room: surround.state)
        player.setTracks(tracks, master: master)
        viewport.waveform?.startLink()
        tellHost()
        if player.host == nil { nameLink() }
        soundsChanged()
    }
    private func nameLink() { player.nameLink(order.map { tracks[$0].sample == nil ? "" : tracks[$0].name }, order: order) }
    /// The speakers, or where the sources are.
    private func follow(_ room: SurroundState) {
        player.setRoom(room)
        // What moves a source starts from where it's set.
        if player.usesRoom { follow(tracks) }
    }
    @ObservationIgnored private var storedTracks = (0..<SamplerRenderer.trackCount).map { SamplerTrack(id: $0) }
    /// Only what is told apart from the tracks.
    private var lfoRates: [Double?] { storedTracks.flatMap { $0.lfos.map(\.rate) } }
    private var ranges: [SamplerLFO.Range] { storedTracks.flatMap { $0.lfos.map(\.range) + $0.envs.map(\.range) } }
    private var modulationAmounts: [SamplerModulation] { storedTracks.flatMap(\.modulations) }
    private(set) var master = SamplerTrack(id: SamplerRenderer.master) {
        didSet {
            guard master != oldValue else { return }
            player.setTracks(tracks, master: master)
            motion.setTracks(tracks, master: master, room: surround.state)
        }
    }
    /// The tracks from left to right in the mixer, where they are dragged: each keeps its index in `tracks`, and with it its effects, its notes and
    /// what is wired to it.
    private(set) var order = Array(0..<SamplerRenderer.trackCount) { didSet { if order != oldValue { nameLink() } } }
    /// The track shown over the mixer, whose effects are under it. Or the master, which only has effects.
    var selection = 0 {
        didSet {
            if selection != oldValue { stopWiring() }
            if !alsoSelected.isEmpty { alsoSelected = [] }
        }
    }
    /// The tracks selected with it, which only follow it in the mixer. Never the master.
    private(set) var alsoSelected: Set<Int> = []
    /// The line shown under the waveform, or the ENV or the LFO in place of it.
    var shownLine = SamplerLine.amp { didSet { shownSource = nil } }
    var shownSource: SamplerSource? {
        // Another track may not have it, or it was taken out.
        get {
            switch chosenSource {
            case .lfo(let index)?: .lfo(track.lfos[index].isAdded ? index : 0)
            case .env(let index)?: .env(track.envs[index].isAdded ? index : 0)
            // The others have nothing to show.
            default: nil
            }
        }
        set {
            if newValue != chosenSource { stopWiring() }
            chosenSource = newValue
        }
    }
    private var chosenSource: SamplerSource?
    /// What the next control clicked, or turned in a plugin's window, is for.
    enum Wiring: Equatable {
        /// It's wired to the ENV or the LFO shown, or unwired from it.
        case shown
        /// It's what a modulation of the list moves, or what moves it.
        case target(UUID), source(UUID)
    }
    private(set) var wiring: Wiring?
    var isWiring: Bool { wiring != nil }
    let player: SamplerPlayer
    /// What the LFOs and the ENVs move, on screen.
    @ObservationIgnored let motion: SamplerMotion
    let midi: MIDIInput
    @ObservationIgnored let viewport = SamplerViewport()

    /// "Sampler", in the main window, also sends what is selected there.
    var sendsWhenOpened: Bool { didSet { defaults?.set(sendsWhenOpened, forKey: "samplerSendsWhenOpened") } }

    /// Several portions of a sound go on one track, with the whole of it, as the regions that its keys play. Otherwise, each goes on a track of its own.
    var sendsRegions: Bool { didSet { defaults?.set(sendsRegions, forKey: "samplerSendsRegions") } }

    /// The room: the speakers, and where the sources of the tracks are. Apart from the tracks, so that a source that is dragged doesn't make the whole window again.
    let surround: SamplerSurround

    // MARK: Folded or not

    var isMixerShown: Bool { didSet { defaults?.set(isMixerShown, forKey: "samplerShowsMixer") } }
    var isLineShown: Bool { didSet { defaults?.set(isLineShown, forKey: "samplerShowsEnvelope") } }

    // MARK: Modules

    /// Where the parts of the window are.
    let layout: SamplerLayout

    var moduleState: SamplerModuleState {
        SamplerModuleState(isLineShown: isLineShown, isMixerShown: isMixerShown, showsGrain: showsGrain,
                           showsModulations: isModulationShown && !layout.arrangement.tile.modules.contains(.modulations), isArranging: layout.isArranging)
    }

    func arrangeModules(_ isArranging: Bool) {
        stopWiring()
        layout.isArranging = isArranging
    }

    /// The most room that the modules can have on the screen of the window.
    func largestModules(in window: NSWindow?) -> CGSize {
        guard let window, let screen = window.screen ?? .main else { return CGSize(width: 1400, height: 800) }
        let content = window.contentRect(forFrameRect: screen.visibleFrame).size
        // Without the margins and the top bar.
        return CGSize(width: content.width - 20, height: content.height - 20 - SamplerTopBar.height)
    }

    // MARK: Keyboard

    nonisolated static let velocities = 1.0...127, transpositions = -24.0...24

    /// What becomes of how hard a key is hit.
    var velocityCurve: VelocityCurve { didSet { if velocityCurve != oldValue { defaults?.set(try? JSONEncoder().encode(velocityCurve), forKey: "samplerVelocityCurve") } } }
    /// How hard the computer's keys and those of the small piano are hit, from 1 to 127.
    var keyVelocity: Double { didSet { if keyVelocity != oldValue { defaults?.set(keyVelocity, forKey: "samplerKeyVelocity") } } }
    /// The sustain pedal holds the notes. Otherwise it's only a source of modulation.
    var usesPedal: Bool {
        didSet {
            defaults?.set(usesPedal, forKey: "samplerUsesPedal")
            if !usesPedal { movePedal(isDown: false) }
        }
    }
    /// In semitones, for every key. Not kept: a sampler out of tune at launch would look broken. Those that are down stay as they are.
    var transposition = 0.0
    /// A key plays until it's pressed again. Not kept either.
    var holdsNotes = false { didSet { if !holdsNotes, oldValue { releaseAll() } } }
    /// How hard the last key was hit, from 0 to 1, before the curve.
    private(set) var lastVelocity: Double?
    /// The list of modulations in place of the small piano. The keys play all the same.
    var isModulationShown: Bool {
        didSet {
            defaults?.set(isModulationShown, forKey: "samplerShowsModulations")
            if wiring != .shown { stopWiring() }
        }
    }
    /// A key plays every track (mute and solo choose among them), or only the one selected.
    var playsAllTracks: Bool {
        didSet {
            defaults?.set(playsAllTracks, forKey: "samplerPlaysAllTracks")
            releaseAll()
        }
    }
    /// The C that the piano and the computer's keyboard start from.
    private(set) var baseNote = SamplerRenderer.rootNote
    /// The keys that are down.
    private(set) var pressedNotes: Set<Int> = []
    /// What each of them plays, once transposed.
    @ObservationIgnored private var soundingNotes: [Int: Int] = [:]
    /// The keys of the computer that are down, with the note of each: the octave may change meanwhile.
    @ObservationIgnored private var heldKeys: [UInt16: Int] = [:]
    /// Played with `togglePlayback`: held until the sound ends.
    @ObservationIgnored private var isAuditioning = false

    /// The last thing moved on a MIDI keyboard besides its keys, which the list of sources has on top.
    private(set) var lastMIDI: SamplerMIDISource?
    /// The keys of the MIDI keyboards released while the pedal is down.
    @ObservationIgnored private var pedalledNotes: Set<Int> = []
    @ObservationIgnored private var isPedalDown = false
    /// Not while another app is in front: it may be a DAW, played with the same keyboard.
    @ObservationIgnored var hearsMIDI = true { didSet { if !hearsMIDI { releaseAll() } } }

    @ObservationIgnored private var undoSteps: [SamplerEditStep] = []
    @ObservationIgnored private var redoSteps: [SamplerEditStep] = []
    /// From the press of a control (`beginEdit`) to its release.
    @ObservationIgnored private var editStart: [SamplerTrack]?
    @ObservationIgnored private var roomStart: SurroundState?
    @ObservationIgnored private var editDepth = 0

    /// nil: nothing is read nor saved, for the tests.
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private var loading: Task<Void, Never>?

    /// It's in a plug-in: nothing is sent from the main window, and the keys of the computer are first the DAW's.
    let isPlugin: Bool
    /// The computer's keyboard plays notes. In a DAW, only once it's asked for.
    var usesComputerKeys: Bool {
        didSet {
            defaults?.set(usesComputerKeys, forKey: "samplerUsesComputerKeys")
            if !usesComputerKeys { releaseKeys() }
        }
    }
    /// What the last key played, for AudioSuite.
    @ObservationIgnored private(set) var lastNote = SamplerRenderer.rootNote
    /// The keys that the DAW holds.
    private(set) var hostNotes: Set<Int> = []
    @ObservationIgnored private var lastHostVelocity: Double?
    /// Takes the files dropped on the waveform. nil: it takes none.
    @ObservationIgnored var takesFiles: (([URL]) -> Void)?

    /// What was just played, offered for a track, and how many were taken (`SamplerModel+Recording`).
    var offer: Offer?
    @ObservationIgnored var importedRecordings = 0

    /// Told of each step, for the project of the DAW.
    @ObservationIgnored var edited: () -> Void = {}
    /// The sounds may have changed.
    @ObservationIgnored var soundsChanged: () -> Void = {}

    /// `routing` nil: a DAW plays it.
    init(routing: OutputRouting?, defaults: UserDefaults?, isPlugin: Bool = false) {
        self.defaults = defaults
        self.isPlugin = isPlugin
        usesComputerKeys = isPlugin ? defaults?.bool(forKey: "samplerUsesComputerKeys") ?? false : true
        player = SamplerPlayer(routing: routing)
        motion = SamplerMotion(trace: player.renderer.trace)
        motion.pluginWindow = { [weak player] target in
            guard case .plugin(let id, let strip, let parameter) = target, let slot = player?.slot(id, strip: strip), slot.window?.isOpen == true,
                  let travel = slot.parameters.first(where: { $0.id == parameter })?.travel else { return nil }
            return { slot.processor.showValue(travel.value(at: $0), of: parameter) }
        }
        sendsWhenOpened = defaults?.bool(forKey: "samplerSendsWhenOpened") ?? false
        sendsRegions = defaults?.object(forKey: "samplerSendsRegions") as? Bool ?? true
        isModulationShown = defaults?.bool(forKey: "samplerShowsModulations") ?? false
        playsAllTracks = defaults?.object(forKey: "samplerPlaysAllTracks") as? Bool ?? true
        isMixerShown = defaults?.object(forKey: "samplerShowsMixer") as? Bool ?? true
        isLineShown = defaults?.object(forKey: "samplerShowsEnvelope") as? Bool ?? true
        layout = SamplerLayout(defaults: defaults)
        // Each track of a DAW has its own speakers.
        surround = SamplerSurround(defaults: isPlugin ? nil : defaults)
        velocityCurve = defaults?.data(forKey: "samplerVelocityCurve").flatMap { try? JSONDecoder().decode(VelocityCurve.self, from: $0) } ?? VelocityCurve()
        keyVelocity = (defaults?.object(forKey: "samplerKeyVelocity") as? Double ?? 127).clamped(Self.velocities.lowerBound, Self.velocities.upperBound)
        usesPedal = defaults?.object(forKey: "samplerUsesPedal") as? Bool ?? true
        let saved = defaults?.data(forKey: "samplerMIDIInput").flatMap { try? JSONDecoder().decode(MIDIChoice.self, from: $0) }
        midi = MIDIInput(choice: saved ?? .all)
        motion.pluginPosition = { [weak player] in player?.restingPosition(of: $0) }
        midi.choiceChanged = { defaults?.set(try? JSONEncoder().encode($0), forKey: "samplerMIDIInput") }
        surround.changed = { [weak self] in self?.follow($0) }
        player.setRoom(surround.state)
        midi.received = { [weak self] in self?.receive($0) }
        for chain in player.effects {
            // What was moved of a plugin taken out is over.
            chain.slotsChanged = { [weak self] in self.map { $0.player.setTracks($0.tracks, master: $0.master) } }
        }
        player.hostTicked = { [weak self] in self?.followHost() }
        tellHost()
    }

    // MARK: DAW

    /// What its notes do is worked out on the audio thread.
    private func tellHost() {
        guard let host = player.host else { return }
        var keyboard = SamplerHost.Keyboard()
        keyboard.levels = (0...127).map { velocity in
            let output = velocityCurve.output(Double(velocity) / 127)
            return Float(output * output)
        }
        (keyboard.transposition, keyboard.holdsNotes, keyboard.usesPedal, keyboard.tracks) = (Int(transposition), holdsNotes, usesPedal, playedTracks)
        host.setKeyboard(keyboard)
    }

    private func followHost() {
        guard let host = player.host else { return }
        tellHost()
        let notes = host.pressedNotes
        if notes != hostNotes { hostNotes = notes }
        if let velocity = host.lastVelocity, velocity != lastHostVelocity { (lastHostVelocity, lastVelocity) = (velocity, velocity) }
        if let source = host.lastMoved, source != lastMIDI { lastMIDI = source }
    }

    /// It renders at another rate, or for other speakers.
    func hostPrepared() {
        guard let host = player.host else { return }
        surround.need(SamplerHost.format(for: host.currentSpeakers))
        player.hostPrepared()
        tellHost()
    }

    /// The sounds of a project that is opened, by their place in the mixer, before their preset: nothing to undo.
    func restore(_ sounds: [Int: (name: String, content: SamplerTrack.Content)]) {
        tracks = (0..<SamplerRenderer.trackCount).map { place in
            var track = SamplerTrack(id: place)
            guard let sound = sounds[place] else { return track }
            (track.name, track.content, track.loadID) = (sound.name, .loading, UUID())
            track.load(sound.content, track.loadID)
            return track
        }
        order = Array(0..<SamplerRenderer.trackCount)
        selection = 0
        forgetSteps()
    }

    func forgetSteps() { (undoSteps, redoSteps) = ([], []) }

    // MARK: Tracks

    /// The track selected is in grains, or something may put it in grains.
    var showsGrain: Bool { track.sample != nil && (track.grain.isOn || !sources(moving: .parameter(.grain, strip: selection)).isEmpty) }

    /// The one shown over the mixer.
    var track: SamplerTrack {
        get { selection == SamplerRenderer.master ? master : tracks[selection] }
        set { edit(selection) { $0 = newValue } }
    }

    /// What its level and its effects have: those of its sound, or the speakers for the master.
    func channelCount(ofStrip strip: Int) -> Int { strip == SamplerRenderer.master ? surround.state.format.channelCount : tracks[strip].channelCount }

    /// The effects of the track selected, or the master's.
    var effects: EffectChain { player.effects[selection] }

    /// The next track or the previous one, the master being the last. false at either end.
    @discardableResult
    func stepSelection(by step: Int) -> Bool {
        let strips = order + [SamplerRenderer.master], place = (strips.firstIndex(of: selection) ?? 0) + step
        guard strips.indices.contains(place) else { return false }
        selection = strips[place]
        return true
    }

    // MARK: Several tracks

    /// The one shown over the mixer, and those selected with it, from the left.
    var selectedStrips: [Int] { (order + [SamplerRenderer.master]).filter { $0 == selection || alsoSelected.contains($0) } }

    /// ⇧-click: from the one shown to that one. The master is only selected alone.
    func extendSelection(to strip: Int) {
        guard let from = order.firstIndex(of: selection), let to = order.firstIndex(of: strip) else { return selection = strip }
        alsoSelected = Set(order[min(from, to)...max(from, to)]).subtracting([selection])
    }

    /// ⌘-click: one more or one less. The one shown stays.
    func toggleSelection(_ strip: Int) {
        guard order.contains(selection), order.contains(strip) else { return selection = strip }
        if strip != selection { alsoSelected.formSymmetricDifference([strip]) }
    }

    /// Those that a control of the mixer changes together: all that are selected, when it's one of theirs.
    func strips(with strip: Int) -> [Int] { strip == selection || alsoSelected.contains(strip) ? selectedStrips : [strip] }

    /// Its fader or its pan goes to `value`, and those of the tracks selected with it as far, from where they were when it was taken.
    func move(_ strip: Int, to value: Double, in range: ClosedRange<Double>, _ place: (SamplerTrack) -> Double, _ set: (inout SamplerTrack, Double) -> Void) {
        let start = editStart ?? tracks + [master], distance = value - place(start[strip])
        edit { for other in strips(with: strip) { edit(other) { set(&$0, other == strip ? value : (place(start[other]) + distance).clamped(range.lowerBound, range.upperBound)) } } }
    }

    /// Mute or solo: the tracks selected with it become as it does.
    func toggle(_ path: WritableKeyPath<SamplerTrack, Bool>, of strip: Int) {
        let isOn = !(strip == SamplerRenderer.master ? master : tracks[strip])[keyPath: path]
        edit { for other in strips(with: strip) { edit(other) { $0[keyPath: path] = isOn } } }
    }

    /// As they are in the mixer.
    var freeTracks: [Int] { order.filter { tracks[$0].isFree } }

    /// "Track 2": the second in the mixer.
    func title(ofStrip strip: Int) -> String { order.firstIndex(of: strip).map { "Track \($0 + 1)" } ?? "Master" }

    /// To another place of the mixer, from 0.
    func moveTrack(_ strip: Int, to place: Int) {
        guard order.contains(strip) else { return }
        var new = order.filter { $0 != strip }
        new.insert(strip, at: place.clamped(0, new.count))
        guard new != order else { return }
        record(SamplerEditStep(order: (order, new)))
        order = new
    }

    /// Changes what a track, or the master, is set to, not its sound. A step to undo by itself, or part of the gesture under way.
    func edit(_ index: Int, _ change: (inout SamplerTrack) -> Void) {
        edit { if index == SamplerRenderer.master { change(&master) } else { change(&tracks[index]) } }
    }

    /// The effect is one of the sampler's.
    func owns(_ slot: EffectSlot) -> Bool { player.effects.contains { $0.slots.contains { $0 === slot } } }

    /// Each sound in the first track that is free, as long as there is one. Returns the tracks they went to; the first is selected.
    /// `chosen`: the first sound goes there, in place of the one it has, and the others in the free tracks after it, then before it.
    @discardableResult
    func load(_ jobs: [SpotJob], to chosen: Int? = nil) -> [Int] {
        var strips = freeTracks
        if let chosen, let place = order.firstIndex(of: chosen) {
            strips = [chosen] + (order[(place + 1)...] + order[..<place]).filter { tracks[$0].isFree }
        }
        var replaced: [(SamplerTrack, SamplerTrack)] = []
        let places = zip(strips, jobs).map { index, job in
            let before = tracks[index]
            var track = emptied(index)
            track.name = job.name
            track.content = .loading
            track.loadID = UUID()
            // A preset was put there for it.
            if before.isFree { track.waiting = before.waiting }
            tracks[index] = track
            if !before.isFree { replaced.append((before, track)) }
            return (index: index, job: job, loadID: track.loadID)
        }
        guard let first = places.first else { return [] }
        if !replaced.isEmpty { record(SamplerEditStep(changes: replaced)) }
        selection = first.index
        // One after the other: the effects are loaded again for each.
        let previous = loading
        loading = Task {
            await previous?.value
            for place in places where isWanted(place.loadID, by: place.index) {
                let content: SamplerTrack.Content
                do { content = .ready(try await SampleData.load(place.job)) } catch { content = .failed(error.localizedDescription) }
                // Taken out meanwhile, it may still come back.
                tracks[place.index].load(content, place.loadID)
                for index in undoSteps.indices { undoSteps[index].load(content, place.loadID) }
                for index in redoSteps.indices { redoSteps[index].load(content, place.loadID) }
            }
        }
        return places.map(\.index)
    }

    /// A sound that is already in memory, in place of that of a track.
    func put(_ sample: SampleData, named name: String, on strip: Int) {
        guard tracks.indices.contains(strip) else { return }
        let before = tracks[strip]
        var track = emptied(strip)
        (track.name, track.content, track.loadID) = (name, .loading, UUID())
        if before.isFree { track.waiting = before.waiting }
        track.load(.ready(sample), track.loadID)
        tracks[strip] = track
        record(SamplerEditStep(changes: [(before, track)]))
        selection = strip
    }

    /// A track has that sound, or would have it again with an undo or a redo.
    private func isWanted(_ loadID: UUID?, by index: Int) -> Bool { tracks[index].loadID == loadID || (undoSteps + redoSteps).contains { $0.has(loadID) } }

    /// Takes its sound out. What is the mixer's stays for the next one: the fader, the pan and the effects. false when it has none.
    @discardableResult
    func clear(_ index: Int) -> Bool { clear([index]) }

    /// The same for all the tracks selected, in one step.
    func clearSelection() -> Bool { clear(selectedStrips) }

    func clear(_ strips: [Int]) -> Bool {
        let taken = strips.filter { tracks.indices.contains($0) && tracks[$0].content != .empty }
        guard !taken.isEmpty else { return false }
        if taken.contains(selection) { stopWiring() }
        let before = taken.map { tracks[$0] }
        for index in taken { tracks[index] = emptied(index) }
        let changes = before.filter { !$0.isFree }.map { (before: $0, after: tracks[$0.id]) }
        if !changes.isEmpty { record(SamplerEditStep(changes: changes)) }
        return true
    }

    private func emptied(_ index: Int) -> SamplerTrack {
        var track = SamplerTrack(id: index)
        track.volume = tracks[index].volume
        track.pan = tracks[index].pan
        return track
    }

    // MARK: LFOs

    /// How one of the track selected is set.
    func lfo(_ index: Int) -> SamplerLFO {
        access(keyPath: \.lfoRates)
        access(keyPath: \.ranges)
        return track.lfos[index]
    }

    /// Only one of its settings: the other may change without telling.
    func lfoRate(_ index: Int) -> Double? {
        access(keyPath: \.lfoRates)
        return track.lfos[index].rate
    }

    /// Of an LFO or an ENV of the track selected.
    func range(of source: SamplerSource) -> SamplerLFO.Range {
        access(keyPath: \.ranges)
        return track.range(of: source) ?? SamplerLFO.Range()
    }

    /// The range of an LFO or an ENV of the track selected is that of all it moves, in the other tracks too.
    func setRange(_ range: SamplerLFO.Range, of source: SamplerSource) {
        edit {
            edit(selection) { $0.setRange(range, of: source) }
            for index in tracks.indices where hasRow(of: source, on: selection, in: index) {
                edit(index) { track in
                    for row in track.modulations.indices where Self.isRow(track.modulations[row], of: source, on: selection, in: index) { track.modulations[row].range = range }
                }
            }
        }
    }

    private static func isRow(_ row: SamplerModulation, of source: SamplerSource, on owner: Int, in track: Int) -> Bool {
        row.source == (track == owner ? source : source.slot.map { .remote($0, track: owner) })
    }

    private func hasRow(of source: SamplerSource, on owner: Int, in track: Int) -> Bool {
        tracks[track].modulations.contains { Self.isRow($0, of: source, on: owner, in: track) }
    }

    /// The LFO or the ENV that a source of the track selected is, here or on another track.
    private func owner(of source: SamplerSource?) -> (source: SamplerSource, track: Int)? {
        switch source {
        case .lfo?, .env?: (source!, selection)
        case .remote(let slot, let track)?: (SamplerSource(slot: slot), track)
        default: nil
        }
    }

    /// Of the track selected.
    var addedLFOs: [Int] { track.lfos.indices.filter { track.lfos[$0].isAdded } }
    var canAddLFO: Bool { track.sample != nil && track.lfos.contains { !$0.isAdded } }

    /// One more, which is shown.
    func addLFO() {
        guard canAddLFO, let index = track.lfos.firstIndex(where: { !$0.isAdded }) else { return }
        edit(selection) { $0.lfos[index].isAdded = true }
        shownSource = .lfo(index)
    }

    /// The others keep their numbers. Not the first ones.
    func removeLFO(_ index: Int) {
        guard index >= SamplerLFO.firstCount, track.lfos[index].isAdded else { return }
        if shownSource == .lfo(index) { shownSource = addedLFOs.last { $0 < index }.map(SamplerSource.lfo) }
        edit {
            edit(selection) { track in
                track.lfos[index] = SamplerLFO()
                track.modulations.removeAll { $0.isAbout(lfo: index) }
            }
            forget(index) { if case .setting(.lfo(index, _, selection))? = $0.source { true } else { false } }
        }
    }

    /// Unwired from everything, and set as it was at first. What others move of it stays.
    func clearLFO(_ index: Int) {
        edit(selection) { track in
            track.lfos[index] = SamplerLFO()
            track.lfos[index].isAdded = true
            track.modulations.removeAll { $0.source == .lfo(index) }
        }
    }

    // MARK: ENVs

    /// Of the track selected.
    var addedENVs: [Int] { track.envs.indices.filter { track.envs[$0].isAdded } }
    var canAddENV: Bool { track.sample != nil && track.envs.contains { !$0.isAdded } }

    /// One more, which is shown.
    func addENV() {
        guard canAddENV, let index = track.envs.firstIndex(where: { !$0.isAdded }) else { return }
        edit(selection) { $0.envs[index].isAdded = true }
        shownSource = .env(index)
    }

    /// The others keep their numbers. Not the first ones.
    func removeENV(_ index: Int) {
        guard index >= SamplerENV.firstCount, track.envs[index].isAdded else { return }
        if shownSource == .env(index) { shownSource = addedENVs.last { $0 < index }.map(SamplerSource.env) }
        edit {
            edit(selection) { track in
                track.envs[index] = SamplerENV()
                track.modulations.removeAll { $0.source == .env(index) }
            }
            forget(SamplerLFO.count + index)
        }
    }

    /// Unwired from everything, and without any point.
    func clearENV(_ index: Int) {
        edit(selection) { track in
            track.envs[index] = SamplerENV()
            track.envs[index].isAdded = true
            track.modulations.removeAll { $0.source == .env(index) }
        }
    }

    // MARK: Modulations

    /// One of the track selected, with how much and how far it goes. nil once it's taken out.
    func modulation(_ id: UUID) -> SamplerModulation? {
        access(keyPath: \.modulationAmounts)
        return track.modulations.first { $0.id == id }
    }

    /// The only one that a source of the track has, with all it's set to.
    func onlyModulation(of source: SamplerSource) -> SamplerModulation? {
        access(keyPath: \.modulationAmounts)
        let rows = track.modulations.filter { $0.source == source && $0.target != nil }
        return rows.count == 1 ? rows[0] : nil
    }

    /// An LFO or an ENV of the track selected is taken out: what it moved from the other tracks goes too.
    private func forget(_ slot: Int, _ isAlso: (SamplerModulation) -> Bool = { _ in false }) {
        for index in tracks.indices where index != selection && tracks[index].modulations.contains(where: { $0.source == .remote(slot, track: selection) || isAlso($0) }) {
            edit(index) { track in track.modulations.removeAll { $0.source == .remote(slot, track: selection) || isAlso($0) } }
        }
    }

    var canAddModulation: Bool { track.sample != nil && track.modulations.count < SamplerModulation.most }

    /// A row to fill, at the end of the list.
    func addModulation() {
        guard canAddModulation else { return }
        edit(selection) { $0.modulations.append(SamplerModulation()) }
    }

    func removeModulation(_ id: UUID) {
        if wiring == .target(id) || wiring == .source(id) { stopWiring() }
        edit(selection) { $0.modulations.removeAll { $0.id == id } }
    }

    func editModulation(_ id: UUID, _ change: (inout SamplerModulation) -> Void) {
        guard let index = track.modulations.firstIndex(where: { $0.id == id }) else { return }
        let old = track.modulations[index]
        var row = old
        change(&row)
        func range(of source: SamplerSource?) -> SamplerLFO.Range? { owner(of: source).flatMap { tracks[$0.track].range(of: $0.source) } }
        // Another source: its range, but in place of one that was given to the row.
        if row.source != old.source, row.range == range(of: old.source) ?? SamplerLFO.Range(), let new = range(of: row.source) { row.range = new }
        edit {
            edit(selection) { $0.modulations[index] = row }
            guard row.range != old.range || row.source != old.source, let (source, owner) = owner(of: row.source) else { return }
            // When all that an LFO or an ENV moves has the same range, it's its own.
            let isShared = tracks.indices.allSatisfy { track in tracks[track].modulations.allSatisfy { !Self.isRow($0, of: source, on: owner, in: track) || $0.range == row.range } }
            if isShared { edit(owner) { $0.setRange(row.range, of: source) } }
        }
    }

    /// Where a control goes for a place of what moves it, on its own travel.
    func position(_ source: Double, _ row: SamplerModulation) -> Double {
        guard let target = row.target else { return source }
        let strip = target.strip == SamplerRenderer.master ? master : tracks[target.strip]
        let own = switch target {
        case .parameter(let parameter, _): strip.position(of: parameter)
        case .lfo(let lfo, let parameter, _): strip.position(ofLFO: lfo, parameter)
        case .source(let parameter, let source): surround.state[heard(source)].position(of: parameter)
        case .plugin: player.restingPosition(of: target) ?? 0
        }
        return SamplerRoute(amount: row.amount, low: row.range.low, high: row.range.high).value(source, own: own)
    }

    // MARK: Wiring

    /// The next control clicked is wired to the ENV or the LFO shown.
    func startWiring() {
        guard shownSource != nil else { return }
        startWiring(for: .shown)
    }

    func startWiring(for new: Wiring) {
        guard track.sample != nil, wiring != new else { return }
        stopWiring()
        wiring = new
        for (strip, chain) in player.effects.enumerated() {
            for slot in chain.slots {
                slot.processor.watchParameters { [weak self, weak slot] parameter in
                    guard let self, let slot, slot.parameters.contains(where: { $0.id == parameter }) else { return }
                    let target = SamplerTarget.plugin(slot: slot.id, strip: strip, parameter: parameter)
                    // Not one that is being moved.
                    if self.sources(moving: target).isEmpty { self.wire(target) }
                }
            }
        }
    }

    func stopWiring() {
        guard isWiring else { return }
        wiring = nil
        for slot in player.effects.flatMap(\.slots) { slot.processor.watchParameters(nil) }
    }

    /// Of what is being wired.
    var wiringColor: NSColor {
        switch wiring {
        case .target(let id)?: track.modulations.first { $0.id == id }?.source?.color ?? .controlAccentColor
        case .source: .controlAccentColor
        case .shown?, nil: shownSource?.color ?? .controlAccentColor
        }
    }

    /// The control that was asked for.
    func wire(_ target: SamplerTarget) {
        guard let wiring else { return }
        stopWiring()
        switch wiring {
        case .shown: toggle(target)
        case .target(let id): editModulation(id) { if $0.source.map({ SamplerPatch.canMove($0, target, on: selection) }) ?? true { $0.target = target } }
        // The tab of an LFO is the LFO.
        case .source(let id): setSource({ if case .lfo(let index, .lfoRate, _) = target { .lfo(index) } else { .setting(target) } }(), of: id)
        }
    }

    /// A control of several sources of the room at once: each of them is wired, or all of them are unwired.
    func wire(_ targets: [SamplerTarget]) {
        guard let wiring, let first = targets.first else { return }
        guard targets.count > 1 else { return wire(first) }
        switch wiring {
        case .shown:
            stopWiring()
            guard let shownSource else { return }
            let wired = Set(track.targets(of: shownSource)), missing = targets.filter { !wired.contains($0) }
            edit { for target in missing.isEmpty ? targets : missing { toggle(target) } }
        case .target(let id):
            edit {
                wire(first)
                guard let row = modulation(id), row.target == first else { return }
                for target in targets.dropFirst() where canAddModulation { edit(selection) { $0.modulations.append(row.copy(moving: target)) } }
            }
        case .source: wire(first)
        }
    }

    /// An ENV or an LFO asked for by its tab.
    func wire(_ source: SamplerSource) {
        guard case .source(let id)? = wiring else { return }
        stopWiring()
        setSource(source, of: id)
    }

    /// Nothing moves itself.
    func setSource(_ source: SamplerSource, of id: UUID) {
        editModulation(id) { if $0.target.map({ SamplerPatch.canMove(source, $0, on: selection) }) ?? true { $0.source = source } }
    }

    /// Wires it to the ENV or the LFO shown, or unwires it.
    func toggle(_ target: SamplerTarget) {
        guard let shownSource, track.sample != nil, SamplerPatch.canMove(shownSource, target, on: selection) else { return }
        edit(selection) { $0.toggle(target, of: shownSource) }
    }

    /// What moves it, whatever its track.
    func sources(moving target: SamplerTarget) -> [SamplerSource] {
        var sources: Set<SamplerSource> = []
        for track in tracks { for row in track.modulations where row.isOn && isMoved(target, by: row.target) { row.source.map { _ = sources.insert($0) } } }
        return sources.sorted { $0.place < $1.place }
    }

    /// A row for a whole track moves all of its channels.
    private func isMoved(_ target: SamplerTarget, by moved: SamplerTarget?) -> Bool {
        if moved == target { return true }
        guard case .source(let parameter, let source) = target, case .source(parameter, let other)? = moved, source.track == other.track else { return false }
        return (source.side == .mono || other.side == .mono) && isThere(.source(parameter, other))
    }

    /// The one that is heard, for a whole track: the first of its channels.
    private func heard(_ source: SurroundSourceID) -> SurroundSourceID { source.side == .mono ? sources(ofTrack: source.track).first ?? source : source }

    private func isThere(_ target: SamplerTarget) -> Bool {
        switch target {
        case .plugin(let slot, let strip, _): player.slot(slot, strip: strip) != nil
        // A channel that the sound doesn't have.
        case .source(_, let source): source.side == .mono || sources(ofTrack: source.track).contains(source)
        default: true
        }
    }

    /// Those that are still there: a plugin may have been taken out.
    func targets(of source: SamplerSource) -> [SamplerTarget] {
        track.targets(of: source).filter(isThere)
    }

    /// "Semi", "Track 2 Pan", "LFO2 Rate", "Pro-Q 4: Gain".
    func title(of target: SamplerTarget) -> String {
        switch target {
        case .parameter(let parameter, let strip):
            return strip == selection ? parameter.title : "\(title(ofStrip: strip)) \(parameter.title)"
        case .lfo(let lfo, let parameter, let strip): return (strip == selection ? "" : title(ofStrip: strip) + " ") + "\(SamplerLFO.title(lfo)) \(parameter.title)"
        case .plugin(let slot, let strip, let parameter):
            guard let slot = player.slot(slot, strip: strip) else { return "" }
            return "\(slot.plugin.name): \(slot.parameters.first { $0.id == parameter }?.name ?? "")"
        case .source(let parameter, let source):
            return (source.track == selection ? "" : title(ofStrip: source.track) + " ") + "Surround " + (source.side == .mono ? "" : shortTitle(of: source) + " ") + parameter.title
        }
    }

    /// "Velocity", "Track 2 Level", "Track 2 LFO1", "Semi".
    func title(of source: SamplerSource) -> String {
        switch source {
        case .level(let strip), .amp(let strip): "\(title(ofStrip: strip)) \(source.title)"
        case .remote(_, let track): "\(title(ofStrip: track)) \(source.title)"
        case .setting(let target): title(of: target).isEmpty ? "Plugin taken out" : title(of: target)
        default: source.title
        }
    }

    /// The same for a narrow row: "T2 Pan", "T2 Level", "Wheel".
    func shortTitle(of target: SamplerTarget) -> String {
        switch target {
        case .parameter(let parameter, let strip): strip == selection ? parameter.shortTitle : "\(shortTitle(ofStrip: strip)) \(parameter.shortTitle)"
        case .lfo(let lfo, let parameter, let strip): (strip == selection ? "" : shortTitle(ofStrip: strip) + " ") + "L\(lfo + 1) \(parameter.shortTitle)"
        case .plugin(let slot, let strip, let parameter): player.slot(slot, strip: strip).map { slot in slot.parameters.first { $0.id == parameter }?.name ?? "" } ?? "Gone"
        case .source(let parameter, let source):
            (source.track == selection ? "" : shortTitle(ofStrip: source.track) + " ") + (source.side == .mono ? "S. " : "S.\(shortTitle(of: source)) ") + parameter.shortTitle
        }
    }

    func shortTitle(of source: SamplerSource) -> String {
        switch source {
        case .note(let source): source.shortTitle
        case .midi(let source): source.shortTitle
        case .level(let strip): "\(shortTitle(ofStrip: strip)) Level"
        case .amp(let strip): "\(shortTitle(ofStrip: strip)) Pre"
        case .remote(_, let track): "\(shortTitle(ofStrip: track)) \(source.title)"
        case .setting(let target): shortTitle(of: target)
        case .mouseX: "Mouse X"
        case .mouseY: "Mouse Y"
        case .lfo, .env, .constant: source.title
        }
    }

    private func shortTitle(ofStrip strip: Int) -> String { order.firstIndex(of: strip).map { "T\($0 + 1)" } ?? "Mst" }

    // MARK: Notes

    /// With the master selected, all of them. Otherwise, those selected.
    var playedTracks: UInt8 {
        tracks.reduce(0) { $1.sample != nil && (playsAllTracks || track.isMaster || $1.id == selection || alsoSelected.contains($1.id)) ? $0 | 1 << $1.id : $0 }
    }

    /// `level`: how loud, from 0 to 1. Held, it stops a note that plays.
    func press(_ note: Int, level: Float = 1) { press(note, playing: transposed(note), level: level) }

    private func press(_ note: Int, playing sound: Int, level: Float, isAudition: Bool = false) {
        guard !pressedNotes.contains(note) else {
            if holdsNotes { stop(note) }
            return
        }
        // Transposed past the last key there is.
        guard (0...127).contains(sound) else { return }
        pressedNotes.insert(note)
        lastNote = sound
        soundingNotes[note] = sound
        player.press(sound, tracks: playedTracks, velocity: level, isAudition: isAudition)
    }

    /// A key of the computer, or of the small piano.
    func pressOwnKey(_ note: Int) { press(note, level: level(ofVelocity: keyVelocity / 127)) }

    /// Through the curve. The level is the square of the velocity, see `MIDIMessage.level(ofVelocity:)`.
    private func level(ofVelocity velocity: Double) -> Float {
        if lastVelocity != velocity { lastVelocity = velocity }
        let output = velocityCurve.output(velocity)
        return Float(output * output)
    }

    private func transposed(_ note: Int) -> Int { note + Int(transposition) }

    func release(_ note: Int) { if !holdsNotes { stop(note) } }

    private func stop(_ note: Int) {
        guard pressedNotes.remove(note) != nil, let sound = soundingNotes.removeValue(forKey: note) else { return }
        // Transposed meanwhile, two keys may play the same.
        if !soundingNotes.values.contains(sound) { player.release(sound) }
    }

    func releaseAll() {
        heldKeys = [:]
        pressedNotes = []
        soundingNotes = [:]
        pedalledNotes = []
        isAuditioning = false
        player.releaseAll()
    }

    /// Space: the sounds at their own pitch, to their end or for as long as they loop, or stops every note. Those that wait for a key to go up are heard at once.
    func togglePlayback() {
        if player.hasNotes { return releaseAll() }
        guard playedTracks != 0 else { return }
        press(SamplerRenderer.rootNote, playing: SamplerRenderer.rootNote, level: 1, isAudition: true)
        isAuditioning = true
    }

    /// The sounds have ended by themselves.
    func soundEnded() {
        // Held, their keys would have to be pressed twice to play again.
        if holdsNotes { return releaseAll() }
        guard isAuditioning else { return }
        isAuditioning = false
        stop(SamplerRenderer.rootNote)
    }

    // MARK: MIDI

    func receive(_ message: MIDIMessage) {
        guard hearsMIDI else { return }
        switch message {
        case .noteOn(let note, let level):
            pedalledNotes.remove(note)
            // Already down: held by the pedal, or by another keyboard. It starts again.
            release(note)
            player.renderer.inputs[SamplerInputs.place(ofKey: transposed(note))] = 0
            press(note, level: self.level(ofVelocity: Double(level).squareRoot()))
        case .noteOff(let note):
            if isPedalDown, pressedNotes.contains(note) { pedalledNotes.insert(note) } else { release(note) }
        case .controller(let number, let value):
            move(.controller(number), to: value)
            if number == 64, usesPedal { movePedal(isDown: value >= 0.5) }
        case .bend(let value): move(.bend, to: value)
        case .pressure(let value): move(.pressure, to: value)
        case .keyPressure(let note, let value):
            player.renderer.inputs[SamplerInputs.place(ofKey: soundingNotes[note] ?? transposed(note))] = value
            if lastMIDI != .keyPressure { lastMIDI = .keyPressure }
        case .allNotesOff: releaseAll()
        }
    }

    private func movePedal(isDown: Bool) {
        isPedalDown = isDown
        guard !isDown else { return }
        pedalledNotes.forEach(release)
        pedalledNotes = []
    }

    private func move(_ source: SamplerMIDISource, to value: Double) {
        if let place = SamplerInputs.place(of: source) { player.renderer.inputs[place] = value }
        if lastMIDI != source { lastMIDI = source }
    }

    // MARK: Computer keyboard

    /// false when the key isn't one of the sampler's.
    func pressKey(_ code: UInt16, isRepeat: Bool) -> Bool {
        guard usesComputerKeys else { return false }
        if let step = ComputerKeys.octaveSteps[code] {
            if !isRepeat { shiftOctave(by: step) }
            return true
        }
        guard let offset = ComputerKeys.notes[code] else { return false }
        if !isRepeat, heldKeys[code] == nil {
            heldKeys[code] = baseNote + offset
            pressOwnKey(baseNote + offset)
        }
        return true
    }

    func releaseKey(_ code: UInt16) {
        guard let note = heldKeys.removeValue(forKey: code) else { return }
        // Unless another key holds the same note, an octave apart.
        if !heldKeys.values.contains(note) { release(note) }
    }

    /// Their window isn't in front any more: their release would go elsewhere.
    func releaseKeys() { heldKeys.keys.forEach(releaseKey) }

    func shiftOctave(by step: Int) {
        baseNote = (baseNote + step * 12).clamped(PianoLayout.notes.lowerBound, PianoLayout.notes.upperBound - PianoLayout.span)
    }
}

// MARK: Undo

extension SamplerModel: EditRecorder {
    private static let mostSteps = 200
    /// Those that bring a sound back keep it in memory.
    private static let mostClears = 8

    func beginEdit() {
        if editDepth == 0 { (editStart, roomStart) = (tracks + [master], surround.state) }
        editDepth += 1
    }

    func endEdit() {
        guard editDepth > 0 else { return }
        editDepth -= 1
        guard editDepth == 0, let start = editStart else { return }
        editStart = nil
        // Not a sound sent or loaded meanwhile.
        let changes = zip(start, tracks + [master]).filter { $0 != $1 && $0.loadID == $1.loadID && $0.moving(from: $0, to: $1) != $0 }
        let room = roomStart?.needing(surround.state.neededFormat), change = room.flatMap { $0 == surround.state ? nil : (before: $0, after: surround.state) }
        roomStart = nil
        if !changes.isEmpty || change != nil { record(SamplerEditStep(changes: changes.map { (before: $0, after: $1) }, room: change)) }
    }

    private func record(_ step: SamplerEditStep) {
        edited()
        var forgotten = redoSteps
        redoSteps = []
        undoSteps.append(step)
        if undoSteps.count > Self.mostSteps { forgotten.append(undoSteps.removeFirst()) }
        if undoSteps.count(where: \.isClear) > Self.mostClears, let oldest = undoSteps.firstIndex(where: \.isClear) { forgotten.append(undoSteps.remove(at: oldest)) }
        // Their plugins, but for those that are heard or that another step has.
        let kept = Set((player.effects.flatMap(\.slots) + undoSteps.flatMap(\.effects).flatMap { $0.before + $0.after }).map(ObjectIdentifier.init))
        var closed: Set<ObjectIdentifier> = []
        for slot in forgotten.flatMap(\.effects).flatMap({ $0.before + $0.after }) where !kept.contains(ObjectIdentifier(slot)) && closed.insert(ObjectIdentifier(slot)).inserted { slot.close() }
    }

    /// Changes everything at once, in one step to undo: for a preset. `effects`: the plugins that take the place of those of a strip.
    func apply(effects: [(strip: Int, slots: [EffectSlot])], keyboard: SamplerPreset.Keyboard, _ change: (inout [SamplerTrack], inout SamplerTrack, inout SurroundState) -> Void) {
        // The control that is held stays with what it was doing.
        editDepth = 0
        (editStart, roomStart) = (nil, nil)
        stopWiring()
        var step = SamplerEditStep()
        step.isPreset = true
        let before = (tracks: tracks, master: master, room: surround.state, keyboard: self.keyboard)
        var new = (tracks: before.tracks, master: before.master, room: before.room)
        change(&new.tracks, &new.master, &new.room)
        if new.room != before.room {
            surround.set(new.room)
            step.room = (before.room, new.room)
        }
        // Before the plugins: those that go are left as they were set, not where they were moved.
        tracks = new.tracks
        master = new.master
        step.changes = zip(before.tracks + [before.master], tracks + [master]).filter { $0 != $1 }.map { (before: $0, after: $1) }
        for (strip, slots) in effects where !slots.isEmpty || !player.effects[strip].slots.isEmpty { step.effects.append((strip, player.effects[strip].slots, slots)) }
        for effect in step.effects { player.effects[effect.strip].swap(to: effect.after) }
        self.keyboard = keyboard
        if self.keyboard != before.keyboard { step.keyboard = (before.keyboard, self.keyboard) }
        if !step.changes.isEmpty || step.room != nil || step.keyboard != nil || !step.effects.isEmpty { record(step) }
    }

    /// The plugins of the step in the chains again. Those that were there are kept in it, as they are now: some may have been added or taken out meanwhile.
    private func swapEffects(_ step: inout SamplerEditStep, isUndone: Bool) -> Bool {
        for index in step.effects.indices {
            let effect = step.effects[index], chain = player.effects[effect.strip], slots = chain.slots
            chain.swap(to: isUndone ? effect.before : effect.after)
            if isUndone { step.effects[index].after = slots } else { step.effects[index].before = slots }
        }
        return !step.effects.isEmpty
    }

    /// false when there is nothing to undo.
    func undo() -> Bool {
        guard editDepth == 0 else { return true }
        while var step = undoSteps.popLast() {
            let isChanged = apply(step.changes.map { ($0.after, $0.before) }, order: step.order?.before, room: step.room?.before, isPreset: step.isPreset)
            let isSwapped = swapEffects(&step, isUndone: true)
            if let keyboard = step.keyboard { self.keyboard = keyboard.before }
            if isChanged || isSwapped || step.keyboard != nil {
                redoSteps.append(step)
                edited()
                return true
            }
        }
        return false
    }

    func redo() -> Bool {
        guard editDepth == 0 else { return true }
        while var step = redoSteps.popLast() {
            let isChanged = apply(step.changes.map { ($0.before, $0.after) }, order: step.order?.after, room: step.room?.after, isPreset: step.isPreset)
            let isSwapped = swapEffects(&step, isUndone: false)
            if let keyboard = step.keyboard { self.keyboard = keyboard.after }
            if isChanged || isSwapped || step.keyboard != nil {
                undoSteps.append(step)
                edited()
                return true
            }
        }
        return false
    }

    /// false when it changes nothing: it was about a sound that isn't there any more.
    private func apply(_ changes: [(from: SamplerTrack, to: SamplerTrack)], order: [Int]?, room: SurroundState?, isPreset: Bool) -> Bool {
        var isChanged = false
        if let room = room?.needing(surround.state.neededFormat), room != surround.state {
            surround.set(room)
            // What was undone is seen.
            if !isPreset { surround.isShown = true }
            isChanged = true
        }
        if let order, order != self.order {
            self.order = order
            isChanged = true
        }
        for (from, to) in changes {
            let current = from.isMaster ? master : tracks[from.id], new = current.moving(from: from, to: to)
            guard new != current else { continue }
            isChanged = true
            // It may take out what is being wired.
            if new.lfos != current.lfos || new.envs != current.envs || new.modulations != current.modulations { stopWiring() }
            if from.isMaster { master = new } else { tracks[from.id] = new }
            // What is over the mixer is that of the track selected: it's shown, unless that one changes too (a range shared with other tracks).
            guard !isPreset else { continue }
            var mixer = current
            (mixer.volume, mixer.pan, mixer.isMuted, mixer.isSoloed) = (new.volume, new.pan, new.isMuted, new.isSoloed)
            if mixer != new, !alsoSelected.contains(from.id), !changes.contains(where: { $0.from.id == selection }) { selection = from.id }
        }
        return isChanged
    }
}
