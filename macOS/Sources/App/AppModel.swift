import AppKit
import AVFoundation
import Observation

@MainActor @Observable
final class AppModel {
    enum SpotStatus: Equatable {
        case idle, sending(done: Int, of: Int), done(String), failed(String)
    }

    struct ScanProgress: Equatable {
        var done = 0
        /// nil while the disk is being looked through.
        var total: Int?

        var fraction: Double? { total.map { $0 == 0 ? 1 : Double(done) / Double($0) } }
    }

    static let defaultVolume = ListeningVolume.unity

    // MARK: Library

    private(set) var databases: [SoundDatabase] = []
    /// Every category, for the menus that give one.
    private(set) var categories: [SoundCategory] = []
    /// Those of the database chosen in "Files", or of every database.
    private var databaseCategories: [SoundCategory] = []
    /// In the sidebar's database, or in every database.
    private var databaseUncategorizedCount = 0
    /// Where the sounds found are, whatever category is selected, so that another one can be chosen. nil without a search.
    private var categoryMatches: CategoryMatches?
    @ObservationIgnored private var categoryMatchesTask: Task<Void, Never>?

    /// The categories in the sidebar. With a search, only those of the sounds it finds, and the selected one.
    var sidebarCategories: [SoundCategory] {
        var selected: Int64?
        if case .localCategory(let id, _) = scope { selected = id }
        return categoryMatches?.narrow(databaseCategories, keeping: selected) ?? databaseCategories
    }

    /// Those that the search finds, when there is one.
    var uncategorizedCount: Int { categoryMatches?.uncategorized ?? databaseUncategorizedCount }
    private(set) var scans: [Int64: ScanProgress] = [:]
    /// Changes each time the folders may have changed.
    private(set) var treeVersion = 0
    var libraryError: String? { didSet { isShowingLibraryError = libraryError != nil } }
    var isShowingLibraryError = false
    var isCreatingCategory = false
    var newCategoryName = ""
    private(set) var isCategorizing = false
    private(set) var categorization: AutoCategorization? { didSet { isShowingCategorization = categorization != nil } }
    var isShowingCategorization = false
    /// The sounds that scans have added, until the user says whether to categorize them.
    private var soundAdditions: [SoundAddition] = []
    /// The ones to ask about now: one database at a time, and not while the last answer is being carried out.
    /// Nor over a dialog of the sidebar: "Excluded Folders…" stays open while its folders are read again.
    var soundAddition: SoundAddition? { isCategorizing || isShowingCategorization || isShowingSidebarDialog ? nil : soundAdditions.first }
    /// What the menu of a database or a folder asks. Kept once it's closed: its text is still there while it goes away.
    private(set) var sidebarDialog: SidebarDialog?
    var isShowingSidebarDialog = false
    @ObservationIgnored private var pendingCategoryFileIDs: [Int64] = []

    var localBrowseMode: LocalBrowseMode = .files {
        didSet {
            guard localBrowseMode != oldValue else { return }
            // The database chosen in one mode stays chosen in the other: its categories are the ones shown.
            switch (localBrowseMode, scope) {
            case (.categories, .folder(let database, _)):
                scope = .database(database)
            case (.files, .localCategory(_, let database)), (.files, .uncategorized(let database)):
                scope = database.map(LibraryScope.database) ?? .all
            default: break
            }
        }
    }

    /// What the sidebar has selected. It's only nil for the time it takes to put the previous one back.
    var scope: LibraryScope? = .all {
        didSet {
            if scope == nil {
                scope = oldValue ?? .all
            } else if scope != oldValue {
                if let scope, !selectedFolders.contains(scope) { selectedFolders = [] }
                // Somewhere without any of its sounds. While a tab is put back, its own comes after.
                if !isRestoringTab, let library, let scope, !library.fits(in: scope) { self.library = nil }
                if scope?.categoryDatabase != oldValue?.categoryDatabase { reloadCategories() }
                refreshResults()
                // The universe follows the database chosen in the sidebar.
                if universe.isShown { showUniverse() }
            }
        }
    }
    /// The folders selected together in the sidebar with ⌘ or ⇧, to act on them all: two or more, or none. The list shows `scope`, which is one of them.
    private(set) var selectedFolders: Set<LibraryScope> = []
    /// The rows lit in the sidebar. Only folders are selected together: any other row is on its own.
    var sidebarSelection: Set<LibraryScope> {
        get { scope.map { selectedFolders.union([$0]) } ?? [] }
        set {
            let folders = newValue.filter { if case .folder = $0 { true } else { false } }
            let added = newValue.subtracting(sidebarSelection)
            let isOtherRowAdded = added.count == 1 && added.isDisjoint(with: folders)
            if folders.count > 1, !isOtherRowAdded {
                selectedFolders = folders
                // The one shown stays, as long as it's one of them.
                if scope.map(folders.contains) != true { scope = added.intersection(folders).first ?? folders.first }
            } else {
                selectedFolders = []
                // The row just clicked, without the one that was selected before. ⌘-click on the only one leaves it.
                scope = added.count == 1 ? added.first : folders.first ?? newValue.first
            }
        }
    }
    var searchText = "" { didSet { if searchText != oldValue { refreshResults(after: .milliseconds(120)) } } }
    /// What "Search transcript" looks for: only the sounds where it's said are listed. It stays from one database to the next.
    var transcriptText = "" {
        didSet {
            guard transcriptText != oldValue else { return }
            prefersDatabaseSearch = true
            refreshResults(after: .milliseconds(120))
        }
    }
    /// Which of the two searches in the transcripts was used last, that of the list or that of the sound shown: the one whose passages
    /// are colored in the waveform, and gone through by ⌃← and ⌃→. That of the list again with each sound.
    private var prefersDatabaseSearch = true
    /// `transcriptText`, while its field is shown and has a word in it.
    var activeTranscriptText: String { transcriptBar == .searchable && !TranscriptSearch.pieces(transcriptText).isEmpty ? transcriptText : "" }
    /// Where it's said in the sound shown, by channel of its file.
    private(set) var foundPassages: [Int: Portions] = [:]
    private(set) var sort = FileSort.name
    private(set) var sortAscending = true
    /// The columns of the file list, and their presets.
    var fileColumns: FileColumnChoices {
        didSet {
            guard fileColumns != oldValue else { return }
            if savesVolume { fileColumns.save() }
            if fileColumns.shown.contains(where: \.isInFile) != oldValue.shown.contains(where: \.isInFile) { startDetails() }
        }
    }

    private(set) var results: [Int64] = []
    private(set) var resultsVersion = 0
    @ObservationIgnored private var cachedResultSet: (version: Int, ids: Set<Int64>)?

    /// `results`, to look into.
    var resultSet: Set<Int64> {
        if let cachedResultSet, cachedResultSet.version == resultsVersion { return cachedResultSet.ids }
        let ids = Set(results)
        cachedResultSet = (resultsVersion, ids)
        return ids
    }

    // MARK: Tabs

    /// Those of the file list, in order. The one in front (`currentTabID`) keeps its state here, in `scope`, `searchText`…;
    /// the others keep theirs in themselves. Never empty.
    private(set) var tabs: [BrowserTab]
    private(set) var currentTabID: BrowserTab.ID
    /// Selected along with the one in front (⇧-click, ⌘-click), to be closed together. Never has the one in front.
    private(set) var selectedTabIDs: Set<BrowserTab.ID> = []
    /// Once a tab is chosen: the list is scrolled where it was in that tab when its results come.
    @ObservationIgnored var pendingListScroll: ListScrollPosition?
    /// While a tab's state is put back: what changes doesn't search, `restore` does it once.
    @ObservationIgnored private var isRestoringTab = false
    /// Until the library's search started last has given its sounds.
    @ObservationIgnored private var isSearchingLibrary = false

    // MARK: Panel

    /// The panel right of the file list (`InfoPanel`): closed at the first launch, then as the user left it.
    var isPanelShown: Bool {
        didSet {
            guard isPanelShown != oldValue else { return }
            UserDefaults.standard.set(isPanelShown, forKey: "showsPanel")
            // Its library only narrows the list while it's shown.
            if library != nil { refreshResults() } else if isPanelShown { refreshLibraries() }
        }
    }
    var panelPane: PanelPane {
        didSet {
            guard panelPane != oldValue else { return }
            UserDefaults.standard.set(panelPane.rawValue, forKey: "panelPane")
            refreshLibraries()
        }
    }
    var panelWidth: Double { didSet { UserDefaults.standard.set(panelWidth, forKey: "panelWidth") } }
    static let panelWidths = 220.0...520.0

    /// Narrows the list to a library, or to all of them. The sidebar goes to its database when it shows another one.
    func chooseLibrary(_ choice: LibraryFilter?) {
        if let choice, let scope, !choice.fits(in: scope) { self.scope = choice.place(from: scope) }
        library = choice
    }
    /// Left out of the panel's "Libraries". The library chosen goes back to all of them when it's hidden.
    var hiddenLibraries: HiddenLibraries {
        didSet {
            guard hiddenLibraries != oldValue else { return }
            hiddenLibraries.save()
            if let library, hiddenLibraries.hides(library) { chooseLibrary(nil) }
        }
    }
    /// Every manufacturer and library of the sidebar's database (of all of them under "Local sounds"), with all their sounds, for the
    /// "…" of the panel's "Libraries".
    func allLibraries() async -> [Int64: [LibraryNode]] {
        let place = scope?.categoryDatabase.map(LibraryScope.database) ?? .all
        let counts = (try? await store.folderCounts(SearchQuery(""), in: place)) ?? []
        return await Task.detached(priority: .userInitiated) { LibraryNode.tree(from: counts) }.value
    }
    /// The lines of the "Metadata" pane, in order.
    var metadataFields: MetadataFieldChoices { didSet { if metadataFields != oldValue { metadataFields.save() } } }
    /// The library chosen in the panel's "Libraries" (`chooseLibrary`): narrows the list along with the sidebar and the searches, only
    /// while the panel is shown (`activeLibrary`). Kept per tab, forgotten when the sidebar goes where it has no sound.
    private(set) var library: LibraryFilter? {
        didSet {
            guard library != oldValue, isPanelShown else { return }
            refreshResults()
        }
    }
    var activeLibrary: LibraryFilter? { isPanelShown ? library : nil }
    /// The manufacturers of each database with their libraries, counted in every database with the sidebar's category and the searches,
    /// whatever library is chosen.
    private(set) var libraryTree: [Int64: [LibraryNode]] = [:]
    /// Until the first counts of this place are there.
    private(set) var isLoadingLibraries = false
    @ObservationIgnored private var librariesTask: Task<Void, Never>?
    @ObservationIgnored private var librariesPlace: LibraryScope?
    /// The databases whose files scanned before version 10 of the library are being read for their library.
    @ObservationIgnored private var libraryReadTasks: [Int64: Task<Void, Never>] = [:]

    // MARK: Universe

    /// The universe of the database chosen in the sidebar, shown in place of the list.
    let universe: UniverseModel
    /// A name or a description is being written in the list.
    @ObservationIgnored var isEditingText = false
    /// Which sounds get a waveform in the list. Nothing of it is read nor saved with the tests' library.
    var waveformDrawing: WaveformDrawing {
        didSet {
            guard waveformDrawing != oldValue else { return }
            if savesVolume { UserDefaults.standard.set(waveformDrawing.rawValue, forKey: "waveformDrawing") }
            startThumbnails()
            if waveformDrawing == .selected {
                if !universe.isShown { universe.hide(listening: false) }
                if waveform != nil { drawSelected() }
            } else {
                // The rows on screen ask for theirs.
                resultsVersion += 1
            }
        }
    }
    /// Told when a file of the list has new details, such as its waveform.
    @ObservationIgnored var fileChanged: (Int64) -> Void = { _ in }
    /// Told when disks come or go: the files of the list may have been found again or lost.
    @ObservationIgnored var filesAvailabilityChanged: () -> Void = {}

    /// The tab the Settings window shows.
    var settingsTab: SettingsTab = .spot

    let window = WindowCommands()
    @ObservationIgnored let store: LibraryStore
    @ObservationIgnored private var thumbnails: ThumbnailQueue!
    @ObservationIgnored private var details: DetailsQueue!
    @ObservationIgnored private var cache: [Int64: SoundFile] = [:]
    @ObservationIgnored private var lastRefresh = ContinuousClock.now
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var scanTasks: [Int64: Task<Void, Never>] = [:]

    // MARK: Selected file

    /// The one that is shown and played. Several can be selected in the list.
    private(set) var file: SoundFile? { didSet { if file?.id != oldValue?.id { universe.select(file?.id) } } }
    private(set) var activeAudioURL: URL? { didSet { if activeAudioURL != oldValue { updateTranscription() } } }
    private(set) var isLoadingPreview = false
    private(set) var selectedIDs: [Int64] = []
    /// The selected files when they are the channels of one sound. Then `activeAudioURL` is all of them in one file.
    private(set) var multiMono: MultiMonoGroup?
    private(set) var waveform: WaveformData?
    private(set) var waveformError: String?
    /// How high the waveform is drawn: only seen, and back to 100% with each sound.
    var waveformZoom = WaveformZoom()
    /// Where playback starts when there is no selection.
    var cursor = 0
    /// Where ← and →, or ⇧← and ⇧→, left the playhead in the selected portions: playback starts there. nil: at their start.
    private var portionsCursor: Int?
    /// The playhead while nothing plays.
    var restingPlayhead: Int { portionsCursor ?? portions.start ?? cursor }
    /// The arrows being held, the last one pressed last: true is →.
    @ObservationIgnored private var tapeKeys: [Bool] = []
    /// It was playing before ← or → was held: it goes on once released.
    @ObservationIgnored private var resumesAfterTape = false
    /// The channels heard alone, among those shown in the waveform; back to none with each sound. Spotted alone with `spotsSoloedChannel`.
    var soloChannels: Set<Int> = [] {
        didSet {
            // Alone anyway, the channel of a mono sound is heard where it was: its solo only transcribes it.
            player.solo = isMonoShown ? [] : soloChannels
            updateTranscription()
        }
    }
    /// The channel the user soloed, when there is only one: while it's transcribed, it's soloed again in each sound that has it.
    @ObservationIgnored private var followedSolo: FollowedSolo?
    /// Where the sound was in the list, and whether the one before it was further down.
    @ObservationIgnored private var selectedRow: Int?
    @ObservationIgnored private var isGoingUp = false
    @ObservationIgnored private var neighborsTask: Task<Void, Never>?
    /// The names the recorder gave the channels of the file, by channel from 0.
    private(set) var channelNames: [Int: String] = [:]
    var portions = Portions() {
        // Extended while it plays: playback goes on to the new end.
        didSet {
            guard portions != oldValue else { return }
            portionsCursor = nil
            if !portions.isEmpty, let activeAudioURL { player.follow(activeAudioURL, portions) }
        }
    }
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var onsetTask: Task<Void, Never>?
    @ObservationIgnored private var waveformTask: Task<Void, Never>?
    /// From the selection of a sound until its waveform is read: the gain goes down to 0.5 dB under clipping if it clips (`resetsClippingGain`).
    @ObservationIgnored private var guardsGainFromClipping = false
    /// The steps done, and those undone: ⌘Z and ⇧⌘Z (`SoundEdits`). Emptied with each sound.
    @ObservationIgnored private var undoSteps: [EditStep] = []
    @ObservationIgnored private var redoSteps: [EditStep] = []
    /// From the press of a control (`beginEdit`) to its release.
    @ObservationIgnored private var editStart: SoundEdits?
    @ObservationIgnored private var editDepth = 0

    /// What ⌘Z brings back, as it is now.
    var soundEdits: SoundEdits {
        get {
            SoundEdits(clipGain: settings.clipGain, pitchLine: settings.pitchLine, gain: settings.gain, semitones: settings.semitones,
                       speedChange: settings.speedChange, pan: settings.pan, width: settings.width, volume: volume)
        }
        set {
            var next = settings
            next.clipGain = newValue.clipGain
            next.pitchLine = newValue.pitchLine
            next.gain = newValue.gain
            next.semitones = newValue.semitones
            next.speedChange = newValue.speedChange
            next.pan = newValue.pan
            next.width = newValue.width
            if next != settings { settings = next }
            if volume != newValue.volume { volume = newValue.volume }
        }
    }

    /// The clip gain and pitch lines of the sound shown.
    var drawnLines: DrawnLines {
        get { DrawnLines(clipGain: settings.clipGain, pitch: settings.pitchLine) }
        set {
            var next = settings
            next.clipGain = newValue.clipGain
            next.pitchLine = newValue.pitch
            settings = next
        }
    }

    /// The same at each move of the mouse while a line is dragged: heard at once, but the views only hear of it from `endDrawing`.
    /// Many of them read `settings`: the whole window was laid out again each time, 17 to 33 ms, and the line lagged behind the mouse.
    func draw(_ lines: DrawnLines) {
        var next = settings
        next.clipGain = lines.clipGain
        next.pitchLine = lines.pitch
        // Its `didSet` is there too: only the observers are left out.
        _settings = next
    }

    /// Even when the last value is the one they were given: setting `settings` to what it already is tells nobody.
    func endDrawing() { withMutation(keyPath: \.settings) {} }

    func clearClipGain() {
        let before = drawnLines
        settings.clipGain = ClipGain()
        recordLineEdit(from: before)
    }

    func clearPitchLine() {
        let before = drawnLines
        settings.pitchLine = PitchLine()
        recordLineEdit(from: before)
    }

    /// Removes the points of both lines that are in the selected portions, in one step to undo. false when there is none: then
    /// the key does what it does elsewhere. Nor while they're hidden.
    func deleteLinePointsInPortions() -> Bool {
        guard showsLines, !portions.isEmpty else { return false }
        let before = drawnLines
        let after = DrawnLines(clipGain: ClipGain(before.clipGain.envelope.removing(in: portions)),
                               pitch: PitchLine(before.pitch.envelope.removing(in: portions)))
        guard after != before else { return false }
        drawnLines = after
        recordLineEdit(from: before)
        return true
    }

    /// One step to undo: a drag, an added or removed point, a clear.
    func recordLineEdit(from before: DrawnLines) {
        var edits = soundEdits
        edits.clipGain = before.clipGain
        edits.pitchLine = before.pitch
        record(from: edits)
    }

    private func record(from before: SoundEdits) {
        let after = soundEdits
        guard before != after else { return }
        undoSteps.append(EditStep(before: before, after: after))
        redoSteps = []
    }

    /// false when there is nothing to undo, so that ⌘Z goes on to the menu.
    func undoEdit() -> Bool {
        guard let step = undoSteps.popLast() else { return false }
        redoSteps.append(step)
        soundEdits = soundEdits.moving(from: step.after, to: step.before)
        return true
    }

    func redoEdit() -> Bool {
        guard let step = redoSteps.popLast() else { return false }
        undoSteps.append(step)
        soundEdits = soundEdits.moving(from: step.before, to: step.after)
        return true
    }

    let routing: OutputRouting
    let effects: EffectChain
    let player: PreviewPlayer
    let sampler: SamplerModel
    var settings = AudioSettings() {
        didSet {
            player.settings = settings
            UserDefaults.standard.set(settings.keepsLength, forKey: "keepsLength")
            if settings.conversion != oldValue.conversion {
                // Other channels.
                soloChannels = []
                followedSolo = nil
                if let activeAudioURL { loadWaveform(from: activeAudioURL) }
            }
        }
    }
    /// A soloed channel is heard where it is, or else on `soloOutput`.
    var soloesInPlace: Bool {
        didSet {
            UserDefaults.standard.set(soloesInPlace, forKey: "soloesInPlace")
            player.soloOutput = soloesInPlace ? nil : soloOutput
        }
    }
    var soloOutput: SoloOutput {
        didSet {
            UserDefaults.standard.set(soloOutput.savedValue, forKey: "soloOutput")
            player.soloOutput = soloesInPlace ? nil : soloOutput
        }
    }
    var volume: Double {
        didSet {
            player.volume = volume
            sampler.player.volume = volume
            if savesVolume { UserDefaults.standard.set(volume, forKey: "volume") }
        }
    }
    /// Not in the tests: they turn it down, and one that crashes can't put it back.
    @ObservationIgnored private let savesVolume: Bool
    /// Opened by its user, not by a test or on another library.
    var isAtHome: Bool { savesVolume }
    var autoplays: Bool { didSet { UserDefaults.standard.set(autoplays, forKey: "autoplays") } }
    /// Clipping safety: the gain goes down to 0.5 dB under clipping when the newly selected sound would clip with it.
    var resetsClippingGain: Bool { didSet { UserDefaults.standard.set(resetsClippingGain, forKey: "resetsClippingGain") } }
    /// The pitch slider goes back to its middle with each sound, its speed change too.
    var resetsPitch: Bool { didSet { UserDefaults.standard.set(resetsPitch, forKey: "resetsPitch") } }
    /// The playhead of a newly selected sound goes past the silence at its start (`SoundOnset`).
    var skipsSilence: Bool { didSet { UserDefaults.standard.set(skipsSilence, forKey: "skipsSilence") } }

    /// How far ⇧← and ⇧→ move the playhead, in seconds of the sound (`jump`).
    var jumpSeconds: Double {
        didSet {
            let clamped = jumpSeconds.clamped(Self.jumpLengths.lowerBound, Self.jumpLengths.upperBound)
            if clamped != jumpSeconds { jumpSeconds = clamped }
            UserDefaults.standard.set(clamped, forKey: "jumpSeconds")
        }
    }
    static let jumpLengths = 0.01...600.0

    /// Whether `pitchProgram` changes the pitch when the length is kept, instead of Apple's Time Pitch.
    var usesPitchProgram: Bool {
        didSet {
            UserDefaults.standard.set(usesPitchProgram, forKey: "usesPitchProgram")
            settings.program = activePitchProgram
        }
    }
    /// Kept when it isn't used.
    var pitchProgram: PitchProgram {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(pitchProgram), forKey: "pitchProgram")
            settings.program = activePitchProgram
        }
    }
    private var activePitchProgram: PitchProgram? { usesPitchProgram ? pitchProgram : nil }

    /// Turns MS decoding on for the stereo files with "MS" in their name, and off for the others, as they are selected.
    var autoDecodesMS: Bool {
        didSet {
            UserDefaults.standard.set(autoDecodesMS, forKey: "autoDecodesMS")
            if autoDecodesMS { settings.decodesMS = multiMono == nil && file.map { $0.channels == 2 && MidSideName.matches($0.name) } == true }
        }
    }
    /// Mono files selected together that are the channels of one sound are heard, shown and spotted as one, see `MultiMonoGroup`.
    var combinesMultiMono: Bool {
        didSet {
            UserDefaults.standard.set(combinesMultiMono, forKey: "combinesMultiMono")
            select(selectedIDs, showing: file)
        }
    }

    /// Where "Spot to" sends the sounds. Live, REAPER and Cubase get Soundiver's companion script/extension as soon as chosen: they only read it at launch.
    var spotTarget: SpotTarget {
        didSet {
            UserDefaults.standard.set(spotTarget.rawValue, forKey: "spotTarget")
            spotTarget.prepareExtension()
        }
    }
    /// What to do in a DAW before it can take sounds (Ableton Live, Logic Pro, REAPER, Cubase, DaVinci Resolve, Premiere Pro, SoundCraft).
    private(set) var spotSetup: SpotSetup?
    let spottedFiles: SpottedFilesKeeper
    var isShowingSpotSetup = false

    var portionPlacement: PortionPlacement { didSet { UserDefaults.standard.set(portionPlacement.rawValue, forKey: "portionPlacement") } }

    var warnsAboutChannels: Bool { didSet { UserDefaults.standard.set(warnsAboutChannels, forKey: "warnsAboutChannels") } }
    /// While a channel is soloed, only it is spotted, as a mono clip (`AudioSettings.spottedChannel`). Only for the sound shown.
    var spotsSoloedChannel: Bool { didSet { UserDefaults.standard.set(spotsSoloedChannel, forKey: "spotsSoloedChannel") } }
    /// Before folders are left out of a database, and before a database is removed: "Don't warn me again" turns them off, Settings → Edit back on.
    var asksBeforeExcluding: Bool { didSet { UserDefaults.standard.set(asksBeforeExcluding, forKey: "asksBeforeExcluding") } }
    var asksBeforeRemoving: Bool { didSet { UserDefaults.standard.set(asksBeforeRemoving, forKey: "asksBeforeRemoving") } }
    /// The shortcuts, chosen in Settings, "Keystrokes" (`KeyCommands`).
    let keys: KeyBindings
    let updater = AppUpdater()
    /// The same, for the checkbox of the warning itself.
    var skipsChannelWarning: Bool {
        get { !warnsAboutChannels }
        set { warnsAboutChannels = !newValue }
    }

    /// Custom app accent color; `nil` uses `RGBColor.defaultAccent`.
    var accentColor: RGBColor? { didSet { RGBColor.save(accentColor, forKey: "accentColor") } }
    /// Custom color of the waveforms, in the list and in the bottom panel; `nil` uses `RGBColor.defaultWaveform`.
    var waveformColor: RGBColor? { didSet { RGBColor.save(waveformColor, forKey: "waveformColor") } }
    /// Custom waveform selection highlight color; `nil` uses `RGBColor.defaultWaveformHighlight`.
    var waveformHighlightColor: RGBColor? { didSet { RGBColor.save(waveformHighlightColor, forKey: "waveformHighlightColor") } }
    var effectiveAccentColor: RGBColor { accentColor ?? .defaultAccent }
    var effectiveWaveformColor: RGBColor { waveformColor ?? .defaultWaveform }
    var effectiveWaveformHighlightColor: RGBColor { waveformHighlightColor ?? .defaultWaveformHighlight }
    /// The clip gain and pitch lines over the big waveform, shown or hidden with `LinesButton`. What they do is heard either way.
    var showsLines: Bool { didSet { UserDefaults.standard.set(showsLines, forKey: "showsLines") } }
    /// The spectrogram behind the big waveform, shown or hidden with `SpectrogramButton`.
    var showsSpectrogram: Bool { didSet { UserDefaults.standard.set(showsSpectrogram, forKey: "showsSpectrogram") } }
    /// Custom tint of the spectrogram; `nil` uses `RGBColor.defaultSpectrogram`.
    var spectrogramColor: RGBColor? { didSet { RGBColor.save(spectrogramColor, forKey: "spectrogramColor") } }
    var effectiveSpectrogramColor: RGBColor { spectrogramColor ?? .defaultSpectrogram }
    /// How opaque the spectrogram is, over the background and under the waveform.
    var spectrogramOpacity: Double { didSet { UserDefaults.standard.set(spectrogramOpacity, forKey: "spectrogramOpacity") } }
    static let spectrogramOpacities = 0.1...1.0
    static let defaultSpectrogramOpacity = 0.5
    /// The level meter's look. Classic by default.
    var meterStyle: MeterStyle { didSet { UserDefaults.standard.set(meterStyle.rawValue, forKey: "meterStyle") } }
    /// The height of the rows of the file list, from 1 (by default) to 2 times `FileTable.rowHeight`.
    var fileRowScale: Double { didSet { UserDefaults.standard.set(fileRowScale, forKey: "fileRowScale") } }
    static let fileRowScales = 1.0...2.0
    /// Dark, light, or as macOS. Dark by default.
    var appearanceMode: AppearanceMode {
        didSet {
            UserDefaults.standard.set(appearanceMode.rawValue, forKey: "appearanceMode")
            NSApplication.shared.appearance = appearanceMode.appearance
        }
    }

    // MARK: Transcription

    /// The words of the soloed channel, under the waveform.
    let transcription: TranscriptionModel
    let transcriptionLanguages = TranscriptionLanguages()
    /// Whether the soloed channel is transcribed.
    var transcribesSolo: Bool {
        didSet {
            UserDefaults.standard.set(transcribesSolo, forKey: "transcribesSolo")
            updateTranscription()
        }
    }
    /// macOS by default, or Parakeet before macOS 26.
    var transcriptionEngine: TranscriptionEngine {
        didSet {
            guard transcriptionEngine != oldValue else { return }
            UserDefaults.standard.set(transcriptionEngine.rawValue, forKey: "transcriptionEngine")
            updateTranscription()
        }
    }
    /// The language of every file with macOS's recognizer, unless one was chosen for it: "fr_BE".
    var transcriptionLanguage: String {
        didSet {
            UserDefaults.standard.set(transcriptionLanguage, forKey: "transcriptionLanguage")
            updateTranscription()
        }
    }
    /// What the files without a language of their own are transcribed in: `transcriptionLanguage`, or Parakeet's.
    var defaultTranscriptLanguage: String {
        switch transcriptionEngine {
        case .macOS: transcriptionLanguage
        case .parakeet: TranscriptionEngine.parakeetLanguage
        }
    }

    /// The tracks of each file transcribed with a database, from the next one started. Only the mixdowns by default.
    var transcribedTracks: TranscribedTracks { didSet { UserDefaults.standard.set(transcribedTracks.rawValue, forKey: "transcribedTracks") } }

    /// The words of a whole database, kept in the library.
    let databaseTranscription: DatabaseTranscription
    /// Asked before a database is transcribed.
    private(set) var transcriptionRequest: TranscriptionRequest?
    var isConfirmingTranscription = false
    /// The databases waiting for their language.
    private var downloadingDatabases: Set<Int64> = []

    // MARK: Effects

    let effectCatalog = EffectCatalog()
    let effectPresets = EffectPresets()
    let samplerPresets = SamplerPresets()
    @ObservationIgnored var samplerPresetLoading: Task<Void, Never>?
    var samplerPresetError: String?
    /// The chain being saved, or that something went wrong with: the window it's in says so (`EffectAlerts`). nil: the main window's.
    private(set) var alertedChain: EffectChain?
    var isSavingEffectPreset = false
    var newEffectPresetName = ""
    var effectError: String? { didSet { isShowingEffectError = effectError != nil } }
    var isShowingEffectError = false

    private(set) var spotStatus = SpotStatus.idle
    var isConfirmingSpot = false
    /// The track of the sampler that was chosen, whose sound would be replaced.
    private(set) var replacedStrip: Int?
    var isConfirmingReplacement = false
    /// What was last sent to the sampler, and the sounds it made there.
    @ObservationIgnored private var lastSent: (jobs: [SpotJob], sounds: [Int: UUID?])?
    private(set) var channelShortage: ChannelShortage?
    var isShowingChannelShortage = false
    @ObservationIgnored private var spotTask: Task<Void, Never>?
    @ObservationIgnored private var statusTask: Task<Void, Never>?

    /// `library`: another one than the user's, for the tests.
    init(store library: LibraryStore? = nil) throws {
        UserDefaults.standard.register(defaults: ["volume": Self.defaultVolume, "autoplays": true, "warnsAboutChannels": true, "asksBeforeExcluding": true, "asksBeforeRemoving": true, "autoDecodesMS": true, "combinesMultiMono": true, "soloesInPlace": true, "soloOutput": -1, "transcribesSolo": true, "resetsClippingGain": true, "jumpSeconds": 1.0])
        store = try library ?? LibraryStore()
        let tab = BrowserTab()
        tabs = [tab]
        currentTabID = tab.id
        universe = UniverseModel(store: store)
        transcription = TranscriptionModel()
        databaseTranscription = DatabaseTranscription(store: store)
        transcribesSolo = UserDefaults.standard.bool(forKey: "transcribesSolo")
        transcriptionLanguage = UserDefaults.standard.string(forKey: "transcriptionLanguage") ?? Locale.current.identifier
        let engines = TranscriptionEngine.available
        transcriptionEngine = UserDefaults.standard.string(forKey: "transcriptionEngine").flatMap(TranscriptionEngine.init(rawValue:)).flatMap { engines.contains($0) ? $0 : nil } ?? engines[0]
        transcribedTracks = UserDefaults.standard.string(forKey: "transcribedTracks").flatMap(TranscribedTracks.init) ?? .mixdowns
        routing = OutputRouting()
        effects = EffectChain()
        player = PreviewPlayer(routing: routing, effects: effects)
        sampler = SamplerModel(routing: routing, defaults: library == nil ? .standard : nil)
        savesVolume = library == nil && UserDefaults.standard.string(forKey: "libraryPath") == nil
        spottedFiles = SpottedFilesKeeper(list: savesVolume ? AppIdentity.supportFolder.appending(path: "Spotted Files.json") : nil, defaults: savesVolume ? .standard : nil)
        waveformDrawing = savesVolume ? UserDefaults.standard.string(forKey: "waveformDrawing").flatMap(WaveformDrawing.init) ?? .automatic : .automatic
        volume = UserDefaults.standard.double(forKey: "volume")
        autoplays = UserDefaults.standard.bool(forKey: "autoplays")
        skipsSilence = UserDefaults.standard.bool(forKey: "skipsSilence")
        resetsPitch = UserDefaults.standard.bool(forKey: "resetsPitch")
        jumpSeconds = UserDefaults.standard.double(forKey: "jumpSeconds").clamped(Self.jumpLengths.lowerBound, Self.jumpLengths.upperBound)
        resetsClippingGain = UserDefaults.standard.bool(forKey: "resetsClippingGain")
        warnsAboutChannels = UserDefaults.standard.bool(forKey: "warnsAboutChannels")
        asksBeforeExcluding = UserDefaults.standard.bool(forKey: "asksBeforeExcluding")
        asksBeforeRemoving = UserDefaults.standard.bool(forKey: "asksBeforeRemoving")
        spotsSoloedChannel = UserDefaults.standard.bool(forKey: "spotsSoloedChannel")
        autoDecodesMS = UserDefaults.standard.bool(forKey: "autoDecodesMS")
        combinesMultiMono = UserDefaults.standard.bool(forKey: "combinesMultiMono")
        soloesInPlace = UserDefaults.standard.bool(forKey: "soloesInPlace")
        soloOutput = SoloOutput(savedValue: UserDefaults.standard.integer(forKey: "soloOutput"))
        spotTarget = UserDefaults.standard.string(forKey: "spotTarget").flatMap(SpotTarget.init) ?? .proTools
        portionPlacement = UserDefaults.standard.string(forKey: "portionPlacement").flatMap(PortionPlacement.init) ?? .attached
        // The tests type the standard ones, and don't change the user's.
        keys = KeyBindings(defaults: library == nil ? .standard : nil)
        usesPitchProgram = UserDefaults.standard.bool(forKey: "usesPitchProgram")
        var pitchProgram = UserDefaults.standard.data(forKey: "pitchProgram").flatMap { try? JSONDecoder().decode(PitchProgram.self, from: $0) } ?? PitchProgram()
        // Never those of another program's preset.
        if !pitchProgram.executable.isEmpty { pitchProgram.arguments = PitchProgramPreset.arguments(pitchProgram.arguments, for: pitchProgram.name) }
        self.pitchProgram = pitchProgram
        accentColor = RGBColor.load(forKey: "accentColor").flatMap { $0.isClose(to: .defaultAccent) ? nil : $0 }
        waveformColor = RGBColor.load(forKey: "waveformColor").flatMap { $0.isClose(to: .defaultWaveform) ? nil : $0 }
        waveformHighlightColor = RGBColor.load(forKey: "waveformHighlightColor").flatMap { $0.isClose(to: .defaultWaveformHighlight) ? nil : $0 }
        meterStyle = UserDefaults.standard.string(forKey: "meterStyle").flatMap(MeterStyle.init) ?? .classic
        showsLines = UserDefaults.standard.bool(forKey: "showsLines")
        showsSpectrogram = UserDefaults.standard.bool(forKey: "showsSpectrogram")
        spectrogramColor = RGBColor.load(forKey: "spectrogramColor").flatMap { $0.isClose(to: .defaultSpectrogram) ? nil : $0 }
        let spectrogramOpacity = UserDefaults.standard.object(forKey: "spectrogramOpacity") as? Double ?? Self.defaultSpectrogramOpacity
        self.spectrogramOpacity = min(max(spectrogramOpacity, Self.spectrogramOpacities.lowerBound), Self.spectrogramOpacities.upperBound)
        let fileRowScale = UserDefaults.standard.double(forKey: "fileRowScale")
        self.fileRowScale = min(max(fileRowScale, Self.fileRowScales.lowerBound), Self.fileRowScales.upperBound)
        appearanceMode = UserDefaults.standard.string(forKey: "appearanceMode").flatMap(AppearanceMode.init) ?? .dark
        isPanelShown = UserDefaults.standard.bool(forKey: "showsPanel")
        panelPane = UserDefaults.standard.string(forKey: "panelPane").flatMap(PanelPane.init) ?? .metadata
        let panelWidth = UserDefaults.standard.double(forKey: "panelWidth")
        self.panelWidth = panelWidth == 0 ? Self.panelWidths.lowerBound : min(max(panelWidth, Self.panelWidths.lowerBound), Self.panelWidths.upperBound)
        metadataFields = MetadataFieldChoices.load()
        fileColumns = FileColumnChoices.load()
        hiddenLibraries = HiddenLibraries.load()
        NSApplication.shared.appearance = appearanceMode.appearance
        thumbnails = ThumbnailQueue(store: store) { [weak self] id in await self?.thumbnailReady(id) }
        details = DetailsQueue(store: store) { [weak self] id in await self?.filesChanged([id]) } finished: { [weak self] in await self?.detailsFinished() }
        if savesVolume, let saved = UserDefaults.standard.string(forKey: "fileSort").flatMap(FileSort.init) {
            sort = saved
            sortAscending = !UserDefaults.standard.bool(forKey: "fileSortDescending")
        }
        settings.keepsLength = UserDefaults.standard.bool(forKey: "keepsLength")
        player.soloOutput = soloesInPlace ? nil : soloOutput
        settings.program = activePitchProgram
        player.settings = settings
        player.volume = volume
        sampler.player.volume = volume
        // The tests don't play in the user's DAW.
        if savesVolume { sampler.player.startLink() }
        // The player is told first, then the sampler.
        let (routingChanged, deviceChanged) = (routing.changed, routing.deviceChanged)
        routing.changed = { [sampler] in
            routingChanged()
            sampler.player.outputChanged()
        }
        routing.deviceChanged = { [sampler] in
            deviceChanged()
            sampler.player.outputChanged()
        }
        databases = try store.databases()
        categories = try store.categories()
        databaseCategories = categories
        databaseUncategorizedCount = try store.uncategorizedCount()
        for chain in [effects] + sampler.player.effects {
            chain.refused = { [effectCatalog] plugin, channels in effectCatalog.refuse(plugin, channels: channels) }
        }
        transcriptionLanguages.downloaded = { [weak self] _ in self?.transcription.retry() }
        transcription.library = { [store] in (try? store.transcript(for: $0)) ?? nil }
        databaseTranscription.finished = { [weak self] in self?.transcriptionFinished($0, failures: $1) }
        databaseTranscription.failed = { [weak self] _, error in self?.libraryError = "Couldn't go on transcribing. \(error.localizedDescription)" }
        Task {
            await loadTranscriptionLanguages()
            resumeTranscriptions()
        }
        // Kept up to date for when Live, REAPER or Cubase starts again.
        spotTarget.prepareExtension()
        refreshResults()
        resumeScans()
        readLibraries()
        startThumbnails()
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.volumesChanged() }
            }
        }
    }

    /// A disk was connected, disconnected or renamed: the sidebar's icons and the list's waveforms follow, and the databases that came back are read.
    private func volumesChanged() {
        let connected = Set(databases.filter(\.isConnected).map(\.id))
        reloadDatabases()
        filesAvailabilityChanged()
        guard Set(databases.filter(\.isConnected).map(\.id)) != connected else { return }
        resumeScans()
        readLibraries()
        resumeTranscriptions()
        if universe.isShown { showUniverse() }
        startThumbnails()
    }

    // MARK: Databases

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose a folder or a disk to add as a database."
        guard panel.runModal() == .OK else { return }
        panel.urls.forEach(addDatabase)
    }

    /// Folders and disks dropped on the sidebar. false when there are none among what is dropped.
    func addDatabases(_ urls: [URL]) -> Bool {
        let folders = Indexer.folders(among: urls)
        folders.forEach(addDatabase)
        return !folders.isEmpty
    }

    func addDatabase(_ url: URL) {
        let root = url.path(percentEncoded: false)
        let path = root.count > 1 && root.hasSuffix("/") ? String(root.dropLast()) : root
        do {
            if let existing = databases.first(where: { $0.root == path }) {
                scope = .database(existing.id)
                scan(existing.id)
                return
            }
            let id = try store.addDatabase(name: FileManager.default.displayName(atPath: path), root: path)
            reloadDatabases()
            scope = .database(id)
            scan(id)
        } catch { libraryError = error.localizedDescription }
    }

    func rename(_ database: SoundDatabase, to name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        attempt { try store.renameDatabase(database.id, to: name) }
        reloadDatabases()
        if fileColumns.isShown(.database) { resultsVersion += 1 }
    }

    func show(_ dialog: SidebarDialog) {
        sidebarDialog = dialog
        isShowingSidebarDialog = true
    }

    func askToRemove(_ database: SoundDatabase) {
        if asksBeforeRemoving { show(.removing(database)) } else { remove(database) }
    }

    func askToExclude(_ folders: [LibraryFilter]) {
        if asksBeforeExcluding { show(.excluding(folders)) } else { exclude(folders) }
    }

    /// What the menu of a folder is about: all the folders selected when it's one of them, without those that are inside another.
    func foldersActedOn(from folder: SoundFolder) -> [LibraryFilter] {
        guard selectedFolders.contains(.folder(database: folder.databaseID, path: folder.path)) else { return [LibraryFilter(database: folder.databaseID, path: folder.path)] }
        let folders = selectedFolders.compactMap { if case .folder(let database, let path) = $0 { LibraryFilter(database: database, path: path) } else { nil } }
        return folders.filter { folder in !folders.contains { $0 != folder && $0.database == folder.database && ExcludedFolders([$0.path]).contains(folder.path) } }
            .sorted { ($0.database, $0.path) < ($1.database, $1.path) }
    }

    func remove(_ database: SoundDatabase) {
        let task = scanTasks[database.id]
        task?.cancel()
        Task {
            await task?.value
            await databaseTranscription.stop(database.id)
            do {
                try await store.removeDatabase(database.id)
            } catch { libraryError = error.localizedDescription }
            soundAdditions.removeAll { $0.databaseID == database.id }
            if scope?.categoryDatabase == database.id { scope = .all }
            universe.forget()
            cache = [:]
            reloadDatabases()
            reloadCategories()
            refreshResults()
        }
    }

    /// Leaves folders out of their databases, also while one is being scanned: its scan then starts again without them.
    func exclude(_ folders: [LibraryFilter]) {
        for (id, folders) in Dictionary(grouping: folders, by: \.database) {
            let task = scanTasks[id]
            task?.cancel()
            Task {
                await task?.value
                await databaseTranscription.stop(id)
                do {
                    for folder in folders {
                        let removed = try await store.exclude(folder.path, from: id)
                        for index in soundAdditions.indices { soundAdditions[index].fileIDs.subtract(removed) }
                    }
                } catch { libraryError = error.localizedDescription }
                soundAdditions.removeAll(where: \.fileIDs.isEmpty)
                let excluded = ExcludedFolders(folders.map(\.path))
                selectedFolders = []
                if case .folder(id, let path) = scope, excluded.contains(path) { scope = .database(id) }
                if let library, library.database == id, excluded.contains(library.path) { self.library = nil }
                universe.forget()
                libraryChanged()
                if task != nil { scan(id) } else { resumeTranscriptions() }
            }
        }
    }

    /// Brings back a folder that was left out: the database is read again.
    func include(_ path: String, in database: SoundDatabase) {
        attempt { try store.include(path, in: database.id) }
        reloadDatabases()
        // One that is going on has already passed it.
        let task = scanTasks[database.id]
        task?.cancel()
        Task {
            await task?.value
            if databases.first(where: { $0.id == database.id })?.isConnected == true { scan(database.id) }
        }
    }

    /// The databases that were never read to the end, or that have to be read again after an update of the app.
    private func resumeScans() {
        for database in databases where database.indexed == nil && database.isConnected { scan(database.id) }
    }

    /// Looks for new, changed and deleted files.
    func scan(_ id: Int64) {
        guard scanTasks[id] == nil, let database = databases.first(where: { $0.id == id }) else { return }
        guard database.isReachable else {
            libraryError = "“\(database.name)” isn't available. Connect its disk and try again."
            return
        }
        scans[id] = ScanProgress()
        scanTasks[id] = Task {
            do {
                let added = try await Indexer.scan(database, in: store) { done, total in
                    await self.scanAdvanced(id, ScanProgress(done: done, total: total))
                }
                soundsAdded(added, to: id)
            } catch is CancellationError {
            } catch { libraryError = "Couldn't finish reading “\(database.name)”. \(error.localizedDescription)" }
            scans[id] = nil
            scanTasks[id] = nil
            libraryChanged()
            readLibraries()
            startThumbnails()
            resumeTranscriptions()
        }
    }

    /// Asks whether to categorize them, along with those of the same database that are still waiting for an answer.
    private func soundsAdded(_ ids: [Int64], to database: Int64) {
        guard !ids.isEmpty else { return }
        if let index = soundAdditions.firstIndex(where: { $0.databaseID == database }) {
            soundAdditions[index].fileIDs.formUnion(ids)
        } else {
            soundAdditions.append(SoundAddition(databaseID: database, fileIDs: Set(ids)))
        }
    }

    private func scanAdvanced(_ id: Int64, _ progress: ScanProgress) {
        scans[id] = progress
        // Files show up while the scan goes on.
        guard progress.done > 0, lastRefresh.duration(to: .now) > .seconds(1) else { return }
        libraryChanged()
    }

    private func libraryChanged() {
        lastRefresh = .now
        cache = [:]
        reloadDatabases()
        reloadCategories()
        refreshResults()
    }

    private func reloadDatabases() {
        attempt { databases = try store.databases() }
        treeVersion += 1
    }

    // MARK: Local Categories

    private func reloadCategories() {
        let database = scope?.categoryDatabase
        var selected: Int64?
        if case .localCategory(let id, _) = scope { selected = id }
        attempt {
            categories = try store.categories()
            databaseCategories = database == nil ? categories : try store.categories(in: database, keeping: selected)
            databaseUncategorizedCount = try store.uncategorizedCount(in: database)
        }
        refreshCategoryMatches()
        if universe.isShown { universe.categoriesChanged() }
        // Without any category, the sidebar doesn't show "Uncategorized" either.
        if categories.isEmpty, case .uncategorized(let database) = scope { scope = database.map(LibraryScope.database) ?? .all }
    }

    /// Counts the sounds found in each category. The counts shown stay until the new ones are there.
    private func refreshCategoryMatches(after delay: Duration = .zero) {
        categoryMatchesTask?.cancel()
        let query = SearchQuery(searchText), transcript = activeTranscriptText, library = activeLibrary
        categoryMatchesTask = Task { [store, database = scope?.categoryDatabase] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            let matches = query.isEmpty && transcript.isEmpty && library == nil
                ? nil : try? await store.categoryMatches(query, transcript: transcript, library: library, in: database)
            guard !Task.isCancelled else { return }
            categoryMatches = matches
        }
    }

    // MARK: Libraries

    /// Counts the sounds of each library in the sidebar's database (every database under "Local sounds"), with its category and the searches, while the panel shows its
    /// libraries. The counts shown stay until the new ones are there, unless the category changed.
    private func refreshLibraries(after delay: Duration = .zero) {
        librariesTask?.cancel()
        guard isPanelShown, panelPane == .libraries, let scope else {
            isLoadingLibraries = false
            return
        }
        let place = scope.libraryPlace
        if librariesPlace != place {
            librariesPlace = place
            libraryTree = [:]
            isLoadingLibraries = true
        }
        let query = SearchQuery(searchText), transcript = activeTranscriptText
        librariesTask = Task { [store] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            let counts = (try? await store.folderCounts(query, transcript: transcript, in: place)) ?? []
            let tree = await Task.detached(priority: .userInitiated) { LibraryNode.tree(from: counts) }.value
            guard !Task.isCancelled else { return }
            libraryTree = tree
            isLoadingLibraries = false
        }
    }

    /// The libraries of the files scanned before they were kept, read in the background, a database at a time per disk.
    private func readLibraries() {
        for database in databases where database.isConnected && scanTasks[database.id] == nil && libraryReadTasks[database.id] == nil {
            libraryReadTasks[database.id] = Task { [store] in
                let found = (try? await Indexer.readLibraries(of: database, in: store)) ?? false
                libraryReadTasks[database.id] = nil
                guard found else { return }
                cache = [:]
                refreshLibraries()
            }
        }
    }

    func promptNewCategory(assigningTo fileIDs: [Int64] = []) {
        pendingCategoryFileIDs = fileIDs
        newCategoryName = ""
        isCreatingCategory = true
    }

    func confirmNewCategory() {
        let name = newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetIDs = pendingCategoryFileIDs
        pendingCategoryFileIDs = []
        newCategoryName = ""
        guard !name.isEmpty else { return }
        var createdID: Int64?
        attempt { createdID = try store.addCategory(name: name) }
        if let createdID, !targetIDs.isEmpty {
            attempt { try store.setCategory(createdID, for: targetIDs) }
            filesChanged(targetIDs)
        }
        reloadCategories()
        if scope?.dependsOnCategories == true { refreshResults() }
    }

    func cancelNewCategory() {
        pendingCategoryFileIDs = []
        newCategoryName = ""
    }

    func renameCategory(_ category: SoundCategory, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != category.name else { return }
        attempt { try store.renameCategory(category.id, to: trimmed) }
        reloadCategories()
        if fileColumns.isShown(.category) { resultsVersion += 1 }
    }

    func removeCategory(_ category: SoundCategory) {
        attempt { try store.removeCategory(category.id) }
        if case .localCategory(category.id, let database) = scope { scope = database.map(LibraryScope.database) ?? .all }
        cache = [:]
        reloadCategories()
        refreshResults()
    }

    func setCategory(_ categoryID: Int64?, for ids: [Int64]) {
        guard !ids.isEmpty else { return }
        attempt { try store.setCategory(categoryID, for: ids) }
        reloadCategories()
        filesChanged(ids)
        if scope?.dependsOnCategories == true { refreshResults() }
    }

    func categorizeAutomatically() {
        changeCategories { [store] in self.categorization = try await store.categorizeAutomatically() }
    }

    /// The answers to `soundAddition`.
    func categorize(_ addition: SoundAddition) {
        dismiss(addition)
        changeCategories { [store] in self.categorization = try await store.categorizeAutomatically(only: Array(addition.fileIDs)) }
    }

    func dismiss(_ addition: SoundAddition) { soundAdditions.removeAll { $0.id == addition.id } }

    func removeAutomaticCategories() {
        changeCategories { [store] in try await store.removeAutomaticCategories() }
    }

    private func changeCategories(_ change: @escaping () async throws -> Void) {
        guard !isCategorizing else { return }
        isCategorizing = true
        Task {
            do { try await change() } catch { libraryError = error.localizedDescription }
            isCategorizing = false
            libraryChanged()
            // The one that was selected may be gone.
            if case .localCategory(let id, let database) = scope, !categories.contains(where: { $0.id == id }) {
                scope = database.map(LibraryScope.database) ?? .all
            }
        }
    }

    func subfolders(database: Int64, path: String) -> [SoundFolder] {
        (try? store.subfolders(database: database, path: path)) ?? []
    }

    private func startThumbnails() {
        let connected = databases.filter(\.isConnected).map(\.id), isAutomatic = waveformDrawing == .automatic
        Task { if isAutomatic { await thumbnails.start(databases: connected) } else { await thumbnails.stop() } }
        startDetails()
    }

    /// The sound shown, once its big waveform has been read: its file is still in the memory of the system. Those of a multi-mono group too.
    private func drawSelected() {
        guard waveformDrawing == .selected else { return }
        for file in multiMono?.files.compactMap({ $0 }) ?? file.map({ [$0] }) ?? [] where file.peaksState == .pending && file.thumbnail == nil {
            Task { await thumbnails.request(file.id) }
        }
    }

    /// Reads what the columns need from the files of the databases that are there, while one of them needs it.
    private func startDetails() {
        let isNeeded = fileColumns.shown.contains(where: \.isInFile)
        let connected = isNeeded ? databases.filter(\.isConnected).map(\.id) : []
        Task { await details.start(databases: connected) }
    }

    /// The list sorted by what was being read is put in order.
    private func detailsFinished() {
        if sort.isInFile { refreshResults(quietly: true) }
    }

    /// What a column of the list says of a file.
    func text(of column: FileColumn, for file: SoundFile) -> String {
        column.text(for: file, categoryName: column == .category ? file.categoryID.flatMap { id in categories.first { $0.id == id }?.name } : nil,
                    database: databases.first { $0.id == file.databaseID })
    }

    /// The rows on screen are read first.
    func needsDetails(_ file: SoundFile) {
        guard file.details == nil else { return }
        Task { await details.request(file.id) }
    }

    private func attempt(_ body: () throws -> Void) {
        do { try body() } catch { libraryError = error.localizedDescription }
    }

    // MARK: File list

    func sort(by sort: FileSort, ascending: Bool) {
        guard sort != self.sort || ascending != sortAscending else { return }
        self.sort = sort
        sortAscending = ascending
        if savesVolume {
            UserDefaults.standard.set(sort.rawValue, forKey: "fileSort")
            UserDefaults.standard.set(!ascending, forKey: "fileSortDescending")
        }
        refreshResults()
    }

    /// `quietly`: the list is only replaced when the sounds found aren't the same.
    private func refreshResults(after delay: Duration = .zero, quietly: Bool = false) {
        searchTask?.cancel()
        guard !isRestoringTab else { return }
        isSearchingLibrary = true
        refreshCategoryMatches(after: delay)
        refreshLibraries(after: delay)
        searchTask = Task { [store, searchText, scope, sort, sortAscending, transcript = activeTranscriptText, library = activeLibrary] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            do {
                let ids = try await store.search(searchText, transcript: transcript, library: library, in: scope ?? .all, sort: sort,
                                                 ascending: sortAscending)
                if quietly, ids == results, !Task.isCancelled {
                    isSearchingLibrary = false
                    return refreshPassages()
                }
                // The row being written in must not move.
                while isEditingText, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
                guard !Task.isCancelled else { return }
                // S must never send a sound that isn't shown as selected.
                if !selectedIDs.isEmpty { selectedIDs = ids.filter(Set(selectedIDs).contains) }
                results = ids
                resultsVersion += 1
                isSearchingLibrary = false
                refreshPassages()
            } catch {
                guard !Task.isCancelled else { return }
                isSearchingLibrary = false
                libraryError = error.localizedDescription
            }
        }
    }

    /// Rows are read from the library in pages, when they are shown.
    func file(at index: Int) -> SoundFile? {
        guard results.indices.contains(index) else { return nil }
        let id = results[index]
        if let cached = cache[id] { return cached }
        if cache.count > 4000 { cache = [:] }
        let page = results[max(0, index - 50)..<min(results.count, index + 100)].filter { cache[$0] == nil }
        for file in (try? store.files(page)) ?? [] { cache[file.id] = file }
        return cache[id]
    }

    func needsThumbnail(_ file: SoundFile) {
        guard waveformDrawing == .automatic, file.peaksState == .pending, file.thumbnail == nil else { return }
        Task { await thumbnails.request(file.id) }
    }

    private func thumbnailReady(_ id: Int64) { filesChanged([id]) }

    /// The list stays in the same order until the next search, so that rows don't run away from the mouse.
    func setMarked(_ isMarked: Bool, for ids: [Int64]) {
        attempt { try store.setMarked(isMarked, for: ids) }
        filesChanged(ids)
    }

    /// nil goes back to the description of the file itself.
    func setDescription(_ description: String?, for id: Int64) {
        let line = description?.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        attempt { try store.setDescription(line, for: id) }
        filesChanged([id])
    }

    /// Renames the file on disk, in its folder. The extension stays: it's added back when it's left out.
    /// The library keeps its mark, description and category.
    func rename(_ id: Int64, to newName: String) {
        guard let old = cache[id] ?? (try? store.files([id]))?.first else { return }
        var name = newName.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let ext = (old.name as NSString).pathExtension
        if !name.isEmpty, !ext.isEmpty, (name as NSString).pathExtension.caseInsensitiveCompare(ext) != .orderedSame { name += "." + ext }
        guard !name.isEmpty, name != old.name else { return fileChanged(id) }
        let destination = old.url.deletingLastPathComponent().appending(path: name)
        do {
            guard !name.contains("/"), !name.contains(":"), !name.hasPrefix(".") else {
                throw CocoaError(.fileWriteInvalidFileName, userInfo: [NSLocalizedDescriptionKey: "A name can't start with “.” or have “/” or “:” in it."])
            }
            // Only the case changes: it's the same file.
            if name.lowercased() != old.name.lowercased(), FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) {
                throw CocoaError(.fileWriteFileExists, userInfo: [NSLocalizedDescriptionKey: "There is already a file named “\(name)” in this folder."])
            }
            try FileManager.default.moveItem(at: old.url, to: destination)
            do { try store.renameFile(id, to: name) } catch {
                try? FileManager.default.moveItem(at: destination, to: old.url)
                throw error
            }
        } catch {
            libraryError = "Couldn't rename “\(old.name)”. \(error.localizedDescription)"
            return fileChanged(id)
        }
        if id == file?.id, activeAudioURL == old.url { activeAudioURL = destination }
        filesChanged([id])
    }

    private func filesChanged(_ ids: [Int64]) {
        let shown = ids.filter { cache[$0] != nil }
        for changed in (try? store.files(shown)) ?? [] {
            cache[changed.id] = changed
            if changed.id == file?.id { file = changed }
            fileChanged(changed.id)
        }
    }

    // MARK: Tabs

    /// The title of a tab: what is searched in it.
    func title(of tab: BrowserTab) -> String {
        BrowserTab.title(searching: tab.id == currentTabID ? searchText : tab.searchText)
    }

    /// Next to the one in front, in the same place of the sidebar, without a search nor a selection. Its search field gets the keyboard.
    func openTab() {
        saveCurrentTab()
        var tab = BrowserTab(scope: scope ?? .all, localBrowseMode: localBrowseMode)
        // Without a search, it finds what this one shows: at once.
        if searchText.isEmpty, activeTranscriptText.isEmpty, activeLibrary == nil { tab.results = tabs.first { $0.id == currentTabID }?.results }
        let index = tabs.firstIndex { $0.id == currentTabID } ?? tabs.count - 1
        tabs.insert(tab, at: index + 1)
        selectedTabIDs = []
        let chain = (try? effects.snapshot()) ?? []
        restore(tab)
        window.focusSearch()
        if !chain.isEmpty { copyEffects(chain, into: tab.id) }
    }

    /// The new tab's own plugins, as those of the tab it comes from: they're loaded meanwhile, and only go in if it has none yet.
    private func copyEffects(_ chain: [EffectState], into id: BrowserTab.ID) {
        Task {
            let (slots, failures) = await EffectChain.slots(of: chain)
            if !failures.isEmpty {
                alertedChain = nil
                effectError = failures.joined(separator: "\n")
            }
            if id == currentTabID, effects.slots.isEmpty {
                effects.swap(to: slots)
            } else if let index = tabs.firstIndex(where: { $0.id == id }), id != currentTabID, tabs[index].effects.isEmpty {
                tabs[index].effects = slots
            } else {
                slots.forEach { $0.close() }
            }
        }
    }

    /// A plain click: that one in front, alone selected.
    func selectTab(_ id: BrowserTab.ID) {
        selectedTabIDs = []
        guard id != currentTabID, let tab = tabs.first(where: { $0.id == id }) else { return }
        saveCurrentTab()
        restore(tab)
    }

    func isTabSelected(_ id: BrowserTab.ID) -> Bool { id == currentTabID || selectedTabIDs.contains(id) }

    /// ⇧-click: the tabs from the one in front to that one, which stays in front.
    func extendTabSelection(to id: BrowserTab.ID) {
        guard let current = tabs.firstIndex(where: { $0.id == currentTabID }), let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        selectedTabIDs = Set(tabs[min(current, index)...max(current, index)].map(\.id)).subtracting([currentTabID])
    }

    /// ⌘-click: one more selected tab, or one less. Not the one in front.
    func toggleTabSelection(_ id: BrowserTab.ID) {
        guard id != currentTabID, tabs.contains(where: { $0.id == id }) else { return }
        if selectedTabIDs.remove(id) == nil { selectedTabIDs.insert(id) }
    }

    /// How many tabs `closeTab(id)` closes: all the selected ones when it's one of them.
    func closingCount(of id: BrowserTab.ID) -> Int { isTabSelected(id) ? selectedTabIDs.count + 1 : 1 }

    /// That tab, or all the selected ones when it's one of them. The one after comes in front, or else the one before.
    /// One tab always stays: the one in front, when they were all selected.
    func closeTab(_ id: BrowserTab.ID) {
        var ids: Set<BrowserTab.ID> = isTabSelected(id) ? selectedTabIDs.union([currentTabID]) : [id]
        if ids.count >= tabs.count { ids.remove(currentTabID) }
        guard !ids.isEmpty, let index = tabs.firstIndex(where: { $0.id == currentTabID }) else { return }
        selectedTabIDs.subtract(ids)
        for tab in tabs where ids.contains(tab.id) && tab.id != currentTabID { tab.effects.forEach { $0.close() } }
        guard ids.contains(currentTabID) else {
            tabs.removeAll { ids.contains($0.id) }
            return
        }
        let next = tabs[(index + 1)...].first { !ids.contains($0.id) } ?? tabs[..<index].last { !ids.contains($0.id) }
        tabs.removeAll { ids.contains($0.id) }
        selectedTabIDs = []
        next.map(restore)
    }

    /// false with one tab: nothing to close but the window.
    func closeCurrentTab() -> Bool {
        guard tabs.count > 1 else { return false }
        closeTab(currentTabID)
        return true
    }

    func closeOtherTabs(than id: BrowserTab.ID) {
        selectTab(id)
        for tab in tabs where tab.id != currentTabID { tab.effects.forEach { $0.close() } }
        tabs.removeAll { $0.id != currentTabID }
    }

    private func saveCurrentTab() {
        guard let index = tabs.firstIndex(where: { $0.id == currentTabID }) else { return }
        tabs[index].scope = scope ?? .all
        tabs[index].localBrowseMode = localBrowseMode
        tabs[index].searchText = searchText
        tabs[index].transcriptText = transcriptText
        tabs[index].library = library
        tabs[index].selectedIDs = selectedIDs
        tabs[index].file = file
        tabs[index].sound = file.map {
            TabSound(fileID: $0.id, settings: settings, portions: portions, portionsCursor: portionsCursor, cursor: cursor,
                     soloChannels: soloChannels, undoSteps: undoSteps, redoSteps: redoSteps)
        }
        tabs[index].effects = effects.slots
        tabs[index].scroll = window.fileTable.flatMap { ListScrollPosition(of: $0, results: results) }
        // Not while it's still being searched: it would be the list of before.
        tabs[index].results = isSearchingLibrary ? nil : currentResults
    }

    /// Puts the tab's state in the model, its list at once when it has one. The sound shown is that of the tab,
    /// as it is now in the library, not played.
    private func restore(_ tab: BrowserTab) {
        currentTabID = tab.id
        isRestoringTab = true
        localBrowseMode = tab.localBrowseMode
        scope = available(tab.scope)
        searchText = tab.searchText
        transcriptText = tab.transcriptText
        library = tab.library
        isRestoringTab = false
        let shown = tab.file.flatMap { (try? store.files([$0.id]))?.first }
        let selection = shown == nil ? [] : tab.selectedIDs
        let sound = tab.sound.flatMap { $0.fileID == shown?.id ? $0 : nil }
        // Its plugins in the chain. Those it takes out stay with their tab, or are closed with a tab that is no more.
        for slot in effects.swap(to: tab.effects) where !tabs.contains(where: { $0.effects.contains { $0 === slot } }) { slot.close() }
        pendingListScroll = tab.scroll ?? .top
        if let saved = tab.results, scope == tab.scope, saved.library == activeLibrary, saved.sort == sort, saved.sortAscending == sortAscending {
            show(saved)
            select(selection, showing: shown, autoplay: false, restoring: sound)
            // The library may have changed meanwhile.
            refreshResults(quietly: true)
        } else {
            select(selection, showing: shown, autoplay: false, restoring: sound)
            // Even when nothing else changed: the list selects the tab's sounds again with its results.
            refreshResults()
        }
    }

    private var currentResults: TabResults {
        TabResults(ids: results, library: activeLibrary, sort: sort, sortAscending: sortAscending, categoryMatches: categoryMatches)
    }

    private func show(_ saved: TabResults) {
        searchTask?.cancel()
        categoryMatchesTask?.cancel()
        isSearchingLibrary = false
        categoryMatches = saved.categoryMatches
        foundPassages = [:]
        results = saved.ids
        resultsVersion += 1
    }

    /// What was done to the sound already shown, given back as the tab had it.
    private func restore(_ sound: TabSound) {
        guardsGainFromClipping = false
        settings = sound.applied(to: settings)
        soloChannels = sound.soloChannels
        portions = sound.portions
        portionsCursor = sound.portionsCursor
        cursor = sound.cursor
        undoSteps = sound.undoSteps
        redoSteps = sound.redoSteps
    }

    /// What a tab had chosen in the sidebar, unless its database or category was removed since.
    private func available(_ scope: LibraryScope) -> LibraryScope {
        if let database = scope.categoryDatabase, !databases.contains(where: { $0.id == database }) { return .all }
        if case .localCategory(let id, let database) = scope, !categories.contains(where: { $0.id == id }) {
            return database.map(LibraryScope.database) ?? .all
        }
        return scope
    }

    // MARK: Universe

    func toggleUniverse() {
        if universe.isShown {
            universe.hide(listening: waveformDrawing == .automatic)
            window.focusFileList()
        } else {
            showUniverse()
        }
    }

    /// The database chosen in the sidebar, or all of them under "Local Sounds".
    private func showUniverse() {
        universe.show(databases: scope?.categoryDatabase.map { [$0] }, connected: databases.filter(\.isConnected))
        universe.select(file?.id)
    }

    /// A click on a dot or on a similar sound: it's selected in the list too, when it's there.
    func selectFromUniverse(_ id: Int64) {
        if let row = results.firstIndex(of: id), let table = window.fileTable {
            table.selectRowIndexes([row], byExtendingSelection: false)
            table.scrollRowToVisible(row)
        } else if let found = try? store.files([id]).first {
            window.fileTable?.deselectAll(nil)
            select([id], showing: found)
        }
    }

    /// Next to the dot under the mouse.
    func universeLabel(for id: Int64) -> String? {
        guard let found = cache[id] ?? (try? store.files([id]))?.first else { return nil }
        let category = found.categoryID.flatMap { id in categories.first { $0.id == id }?.name }
        return category.map { "\(found.name)  ·  \($0)" } ?? found.name
    }

    // MARK: Selected file

    /// `autoplay` false: shown without being played, whatever the setting (a tab that comes back).
    /// `restoring`: what was done to that sound in a tab that comes back, in place of a fresh start.
    func select(_ ids: [Int64], showing newFile: SoundFile?, autoplay: Bool = true, restoring sound: TabSound? = nil) {
        let autoplays = autoplays && autoplay
        selectedIDs = ids
        let group = combinesMultiMono ? multiMonoGroup(of: ids) : nil
        if let group, group == multiMono {
            file = newFile ?? file
            if let sound { restore(sound) }
            return
        }
        guard newFile?.id != file?.id || group != multiMono else {
            if let sound { restore(sound) }
            return
        }
        player.stop()
        previewTask?.cancel()
        onsetTask?.cancel()
        waveformTask?.cancel()
        file = newFile
        activeAudioURL = nil
        isLoadingPreview = false
        waveformZoom = WaveformZoom()
        waveform = nil
        waveformError = nil
        soloChannels = []
        channelNames = [:]
        cursor = 0
        portions = Portions()
        multiMono = group
        // Started where the searched words are first said.
        prefersDatabaseSearch = true
        foundPassages = findPassages()
        cursor = firstPassage ?? 0
        var next = settings
        if autoDecodesMS { next.decodesMS = group == nil && newFile.map(isMidSide) == true }
        next.sourceLayout = group?.format ?? newFile.flatMap { SourceLayout.detect($0.url, name: $0.name) }
        next.clipGain = ClipGain()
        next.pitchLine = PitchLine()
        next.pan = StereoPan()
        next.width = StereoWidth()
        if resetsPitch {
            next.semitones = 0
            next.speedChange = SpeedChange()
        }
        // Before it's heard, from the list's peak when there is one; the waveform tells the rest (MS, conversion, multi-mono).
        if resetsClippingGain, group == nil, let peak = newFile?.thumbnail?.peak, peak * next.linearGain > 1 {
            next.gain = min(next.gain, AudioSettings.gainBelowClipping(peak: peak))
        }
        // The tab's gain was the user's: it isn't lowered again.
        guardsGainFromClipping = resetsClippingGain && sound == nil
        undoSteps = sound?.undoSteps ?? []
        redoSteps = sound?.redoSteps ?? []
        if let sound { next = sound.applied(to: next) }
        let followed = followedSolo
        settings = next
        followedSolo = followed
        let row = newFile.flatMap { results.firstIndex(of: $0.id) }
        if let row, let selectedRow, row != selectedRow { isGoingUp = row < selectedRow }
        selectedRow = row ?? selectedRow
        if transcribesSolo, let followed, let sourceChannels {
            let map = settings.conversion.map(from: sourceChannels)
            if map.isIdentity {
                if let channel = followed.channel(in: group == nil ? newFile?.url : nil, count: sourceChannels) { soloChannels = [channel] }
            } else if map.onlySource(of: followed.channel) != nil {
                soloChannels = [followed.channel]
            }
        }
        if let sound {
            soloChannels = sound.soloChannels
            portions = sound.portions
            portionsCursor = sound.portionsCursor
            cursor = sound.cursor
        }
        // The words searched, and what a tab had, come first.
        let skipsSilence = skipsSilence && sound == nil && firstPassage == nil
        if let group { return combine(group, autoplays: autoplays, skippingSilence: skipsSilence) }
        guard let newFile else { return }
        guard FileManager.default.fileExists(atPath: newFile.path) else {
            waveformError = "This file isn't available. Its disk may be disconnected, or the file was moved."
            return
        }
        activeAudioURL = newFile.url
        start(autoplays: autoplays, skippingSilence: skipsSilence)
        loadWaveform(from: newFile.url)
    }

    /// The selected files, when they are the channels of one sound. Only a few can be.
    private func multiMonoGroup(of ids: [Int64]) -> MultiMonoGroup? {
        guard (2...6).contains(ids.count) else { return nil }
        let files = ids.compactMap { cache[$0] }
        return MultiMonoGroup(files.count == ids.count ? files : (try? store.files(ids)) ?? [])
    }

    /// Puts the files of the group in one, then plays and shows it.
    private func combine(_ group: MultiMonoGroup, autoplays: Bool, skippingSilence skipsSilence: Bool) {
        guard group.files.allSatisfy({ $0.map { FileManager.default.fileExists(atPath: $0.path) } ?? true }) else {
            waveformError = "One of these files isn't available. Its disk may be disconnected, or the file was moved."
            return
        }
        isLoadingPreview = true
        previewTask = Task {
            do {
                let url = try await MultiMonoFile.make(group)
                guard !Task.isCancelled, multiMono == group else { return }
                activeAudioURL = url
                isLoadingPreview = false
                start(autoplays: autoplays, skippingSilence: skipsSilence)
                loadWaveform(from: url)
            } catch {
                guard !Task.isCancelled, multiMono == group else { return }
                isLoadingPreview = false
                waveformError = "Can't put these files together: \(error.localizedDescription)"
            }
        }
    }

    /// The sound just selected, from its start or from where it's first heard.
    private func start(autoplays: Bool, skippingSilence: Bool) {
        guard skippingSilence else {
            if autoplays { play() }
            return
        }
        goToOnset { [self] in
            // The user was quicker.
            guard cursor == 0, portions.isEmpty, !player.isPlaying else { return nil }
            return autoplays
        }
    }

    /// Finds where the sound shown is first heard, then puts the playhead there. `isWanted` is asked just before: nil leaves everything as it is, otherwise whether it plays.
    private func goToOnset(_ isWanted: @escaping () -> Bool?) {
        onsetTask?.cancel()
        guard let url = activeAudioURL else { return }
        let thumbnail = multiMono == nil ? file?.thumbnail : nil
        onsetTask = Task {
            let frame = (try? await SoundOnset.frame(in: url, thumbnail: thumbnail)) ?? 0
            guard !Task.isCancelled, activeAudioURL == url, let plays = isWanted() else { return }
            cursor = frame
            window.waveform?.reveal(frame)
            if plays { play() }
        }
    }

    /// Solos the channel alone (or stops soloing it when it's the only one), or with `adding` toggles it alongside the others.
    func toggleSolo(_ channel: Int, adding: Bool = false) {
        if adding {
            if !soloChannels.insert(channel).inserted { soloChannels.remove(channel) }
        } else {
            soloChannels = soloChannels == [channel] ? [] : [channel]
        }
        followSolo()
    }

    /// ⇧↓ and ⇧↑: solos the channel under or over the soloed one, as they are shown. Without any, the first or the last; past the last or
    /// the first, none, so that they are all heard again.
    func stepSolo(down: Bool) {
        guard let waveform else { return }
        let order = waveform.shownOrder(isNamed: !shownChannelNames.isEmpty)
        let soloed = order.indices.filter { soloChannels.contains(order[$0]) }
        let next = down ? soloed.last.map { $0 + 1 } ?? 0 : (soloed.first ?? order.count) - 1
        soloChannels = order.indices.contains(next) ? [order[next]] : []
        followSolo()
    }

    private func followSolo() {
        followedSolo = soloChannels.count == 1 ? soloChannels.first.map { FollowedSolo(channel: $0, name: shownChannelNames[$0], isMono: isMonoShown && sourceChannels == 1) } : nil
    }

    private func isMidSide(_ file: SoundFile) -> Bool { file.channels == 2 && MidSideName.matches(file.name) }

    // MARK: Transcription

    /// Whether the sound shown has a single channel, once converted.
    private var isMonoShown: Bool { sourceChannels.map { settings.conversion.map(from: $0).gains.count == 1 } ?? false }

    /// Whether a mono sound has its "M" at the right of the waveform, which transcribes it: not a mix of several channels, which can't be.
    var showsMonoBadge: Bool {
        transcribesSolo && isMonoShown && sourceChannels.flatMap { settings.conversion.map(from: $0).onlySource(of: 0) } != nil
    }

    /// The channel of the file that is soloed, when only one is. Once converted or decoded, only when it's still a single one of the file's,
    /// as both sides of a mono sound converted to stereo are: not a mix. With multi-mono files, the file of that channel.
    var transcriptSource: TranscriptSource? {
        guard transcribesSolo, soloChannels.count == 1, let shownChannel = soloChannels.first, let activeAudioURL, let sourceChannels,
              let soloChannel = settings.conversion.map(from: sourceChannels).onlySource(of: shownChannel) else { return nil }
        if let multiMono {
            guard multiMono.files.indices.contains(soloChannel), let file = multiMono.files[soloChannel] else { return nil }
            return TranscriptSource(url: file.url, channel: 0, fileID: file.id)
        }
        guard let file else { return nil }
        return TranscriptSource(url: activeAudioURL, channel: soloChannel, fileID: file.id)
    }

    /// The language chosen for the file being transcribed, nil when it's the default one.
    var fileTranscriptLanguage: String? {
        transcriptSource?.fileID.flatMap { try? store.transcriptLanguage(of: $0) }
    }

    /// For the file being transcribed only. nil goes back to the default language.
    func setFileTranscriptLanguage(_ language: String?) {
        guard let fileID = transcriptSource?.fileID else { return }
        attempt {
            try store.setTranscriptLanguage(language, of: fileID)
            // With its database, it's transcribed again in that language.
            try store.removeTranscripts(of: fileID)
        }
        updateTranscription()
        refreshPassages()
        resumeTranscriptions()
    }

    // MARK: Transcripts of a database

    var transcriptBar: TranscriptBar {
        if let id = scope?.categoryDatabase {
            if databases.first(where: { $0.id == id })?.transcription == .done { return .searchable }
            if databaseTranscription.progress[id] != nil { return .transcribing }
            return downloadingDatabases.contains(id) ? .downloading : .ready
        }
        // "Local Sounds": those that are done are searched together.
        if databases.contains(where: { $0.transcription == .done }) { return .searchable }
        return databaseTranscription.progress.isEmpty ? .unavailable : .transcribing
    }

    /// The database chosen in the sidebar.
    func toggleTranscription() {
        guard let database = databases.first(where: { $0.id == scope?.categoryDatabase }) else { return }
        if databaseTranscription.progress[database.id] != nil { stopTranscription(of: database) } else { askToTranscribe(database) }
    }

    /// It's long: only once the user has confirmed.
    func askToTranscribe(_ database: SoundDatabase) {
        guard database.isReachable else {
            libraryError = "“\(database.name)” isn't available. Connect its disk and try again."
            return
        }
        Task {
            if !transcriptionLanguages.isLoaded { await loadTranscriptionLanguages() }
            guard transcriptionEngine == .parakeet || !transcriptionLanguages.supported.isEmpty else {
                libraryError = TranscriptionError.unavailable.localizedDescription
                return
            }
            transcriptionRequest = TranscriptionRequest(database: database, missingLanguages: missingLanguages(for: database))
            isConfirmingTranscription = true
        }
    }

    /// Downloads the languages that aren't on this Mac, or Parakeet, then starts.
    func confirmTranscription(_ request: TranscriptionRequest) {
        let id = request.database.id
        guard !request.missingLanguages.isEmpty else { return beginTranscription(of: id) }
        downloadingDatabases.insert(id)
        Task {
            defer { downloadingDatabases.remove(id) }
            for language in request.missingLanguages {
                guard await transcriptionLanguages.download(language).value else {
                    libraryError = transcriptionLanguages.error
                    return
                }
            }
            beginTranscription(of: id)
        }
    }

    private func missingLanguages(for database: SoundDatabase) -> [String] {
        let wanted = (try? store.languagesToTranscribe(in: database.id, default: defaultTranscriptLanguage)) ?? []
        return Set(wanted.map { TranscriptionEngine.language(own: $0, default: defaultTranscriptLanguage) }).subtracting(transcriptionLanguages.installed).sorted()
    }

    private func beginTranscription(of id: Int64) {
        if databases.first(where: { $0.id == id })?.transcription == TranscriptionStage.none {
            attempt { try store.setTranscription(.started, of: id) }
            reloadDatabases()
        }
        guard let database = databases.first(where: { $0.id == id }) else { return }
        databaseTranscription.start(database, language: defaultTranscriptLanguage, tracks: transcribedTracks)
    }

    /// What is done is kept: it goes on from there when asked again.
    func stopTranscription(of database: SoundDatabase) {
        if database.transcription == .started {
            attempt { try store.setTranscription(.none, of: database.id) }
            reloadDatabases()
        }
        Task { await databaseTranscription.stop(database.id) }
    }

    func removeTranscripts(of database: SoundDatabase) {
        Task {
            await databaseTranscription.stop(database.id)
            do { try await store.removeTranscripts(in: database.id) } catch { libraryError = error.localizedDescription }
            reloadDatabases()
            refreshResults()
        }
    }

    /// Those that were going on when the app was closed or their disk disconnected, and the sounds added since to those that are done.
    private func resumeTranscriptions() {
        guard transcriptionLanguages.isLoaded else { return }
        for database in databases where database.transcription != .none && database.isConnected && scans[database.id] == nil {
            if missingLanguages(for: database).isEmpty { databaseTranscription.start(database, language: defaultTranscriptLanguage, tracks: transcribedTracks) }
        }
    }

    private func transcriptionFinished(_ id: Int64, failures: Int) {
        guard let database = databases.first(where: { $0.id == id }), database.transcription != .none else { return }
        if database.transcription == .started {
            attempt { try store.setTranscription(.done, of: id) }
            reloadDatabases()
            if failures > 0 {
                libraryError = "\(failures) of the sounds of “\(database.name)” couldn't be transcribed. They're tried again the next time Soundiver is opened."
            }
        }
        if !activeTranscriptText.isEmpty { refreshResults() }
    }

    /// Where the searched words are said in the sound shown. With multi-mono files, each one is a channel.
    private func findPassages() -> [Int: Portions] {
        let text = activeTranscriptText
        guard !text.isEmpty, let file else { return [:] }
        func passages(of file: SoundFile) -> [Int: Portions] {
            let channels = (try? store.transcripts(of: file.id, matching: text)) ?? [:]
            let length = Int(file.duration * file.sampleRate)
            return channels.mapValues { words in
                Self.passages(of: TranscriptSearch.places(of: text, in: words), in: words, sampleRate: file.sampleRate, length: length)
            }.filter { !$0.value.isEmpty }
        }
        guard let multiMono else { return passages(of: file) }
        var found: [Int: Portions] = [:]
        for (channel, file) in multiMono.files.enumerated() { found[channel] = file.flatMap { passages(of: $0)[0] } }
        return found
    }

    private static func passages(of places: [ClosedRange<Int>], in words: [TranscriptWord], sampleRate: Double, length: Int) -> Portions {
        Portions(places.map { place in
            // Rounded up: a frame earlier would still be the word before.
            let start = Int((words[place.lowerBound].start * sampleRate).rounded(.up)).clamped(0, length)
            return start..<max(start + 1, min(length, Int((words[place.upperBound].end * sampleRate).rounded())))
        })
    }

    /// Where each one starts. Heard by several microphones, the same words are only one place, at the first that has them.
    private var passageStarts: [Int] { Portions(foundPassages.values.flatMap(\.ranges)).ranges.map(\.lowerBound) }

    private var firstPassage: Int? { foundPassages.values.compactMap(\.start).min() }

    /// Once another text is searched. The playhead follows, unless something plays or is selected in the waveform.
    private func refreshPassages() {
        let before = firstPassage
        let found = findPassages()
        guard found != foundPassages else { return }
        foundPassages = found
        guard let first = firstPassage, first != before, portions.isEmpty, !player.isPlaying else { return }
        cursor = first
        window.waveform?.reveal(first)
    }

    /// A click on the sound already shown: as if it had just been selected.
    func goToFirstPassage() {
        guard let first = firstPassage else { return }
        prefersDatabaseSearch = true
        placePlayhead(at: first)
        if autoplays, !player.isPlaying { play() }
        window.waveform?.reveal(first)
    }

    /// Whether the search of the sound shown comes before that of the list: typed or gone through last, even when it finds nothing,
    /// or when that of the list finds nothing here.
    private var showsTranscriptSearch: Bool {
        transcription.transcript != nil && !TranscriptSearch.pieces(transcription.search.text).isEmpty && (!prefersDatabaseSearch || foundPassages.isEmpty)
    }

    /// What is colored in the waveform, by channel shown: the places of the search of the sound shown, on the soloed channel, or else
    /// `foundPassages`, on all the channels once they're converted or decoded.
    var shownPassages: [Int: Portions] {
        if showsTranscriptSearch {
            guard let channel = soloChannels.first, let words = transcription.transcript?.words else { return [:] }
            let passages = Self.passages(of: transcription.search.places, in: words, sampleRate: sampleRate, length: frameCount)
            return passages.isEmpty ? [:] : [channel: passages]
        }
        guard !foundPassages.isEmpty, let sourceChannels, let waveform else { return [:] }
        if settings.conversion.map(from: sourceChannels).isIdentity { return foundPassages }
        let all = Portions(foundPassages.values.flatMap(\.ranges))
        return Dictionary(uniqueKeysWithValues: waveform.channels.indices.map { ($0, all) })
    }

    private func transcriptLanguage(of fileID: Int64?) -> String {
        TranscriptionEngine.language(own: fileID.flatMap { try? store.transcriptLanguage(of: $0) }, default: defaultTranscriptLanguage)
    }

    private func updateTranscription() {
        let source = transcriptSource
        transcription.show(source, language: transcriptLanguage(of: source?.fileID))
        // Once the selection has settled.
        neighborsTask?.cancel()
        neighborsTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let neighbors = await transcriptNeighbors()
            if !Task.isCancelled { transcription.prepare(neighbors) }
        }
    }

    /// The soloed channel in the files after and before the one shown in the list, the way the user is going first: their words are then
    /// ready when they're selected.
    func transcriptNeighbors() async -> [TranscriptRequest] {
        guard transcriptSource != nil, multiMono == nil, settings.format == nil, let followedSolo, let file,
              let row = results.firstIndex(of: file.id) else { return [] }
        let neighbors = (isGoingUp ? [row - 1, row + 1] : [row + 1, row - 1]).compactMap { self.file(at: $0) }
        var requests: [TranscriptRequest] = []
        for neighbor in neighbors where !(autoDecodesMS ? isMidSide(neighbor) : settings.decodesMS && neighbor.channels == 2) {
            let (url, channels) = (neighbor.url, neighbor.channels)
            let channel = await Task.detached {
                FileManager.default.fileExists(atPath: url.path) ? followedSolo.channel(in: url, count: channels) : nil
            }.value
            guard let channel else { continue }
            requests.append(TranscriptRequest(source: TranscriptSource(url: url, channel: channel, fileID: neighbor.id),
                                              language: transcriptLanguage(of: neighbor.id)))
        }
        return requests
    }

    /// Finds `text` in the words shown, and goes to the first place that has it.
    func searchTranscript(_ text: String) {
        guard text != transcription.search.text else { return }
        prefersDatabaseSearch = false
        let before = transcription.search.word
        transcription.search.text = text
        transcription.search.update(in: transcription.transcript)
        transcription.search.goToFirst()
        // Typing more of a word that is already there doesn't start it again.
        if transcription.search.word != before { goToFoundWord() }
    }

    /// ⌃← and ⌃→: the place before or after, for the search being typed in, or else the one colored in the waveform.
    /// false when nothing is searched.
    func stepOccurrence(forward: Bool) -> Bool {
        if !window.isSearchingDatabase, window.isSearchingTranscript || showsTranscriptSearch {
            stepTranscriptSearch(forward: forward)
        } else {
            stepPassage(forward: forward)
        }
        return !activeTranscriptText.isEmpty || !transcription.search.text.isEmpty
    }

    /// The next of `foundPassages`, whatever its channel, or the one before, around the ends.
    private func stepPassage(forward: Bool) {
        let starts = passageStarts
        guard let first = starts.first, let last = starts.last else { return }
        prefersDatabaseSearch = true
        // Playing from a place, it's still that one, as long as it has been heard.
        let from = portions.isEmpty && starts.contains(cursor) ? cursor : player.position ?? restingPlayhead
        let frame = forward ? starts.first { $0 > from } ?? first : starts.last { $0 < from } ?? last
        placePlayhead(at: frame)
        window.waveform?.reveal(frame)
        // Space, R and T are then for the sound.
        if window.isSearchingDatabase { window.focusWaveform() }
    }

    /// The next place found, or the one before. false when there is none.
    @discardableResult
    func stepTranscriptSearch(forward: Bool) -> Bool {
        guard transcription.search.step(forward: forward) else { return false }
        prefersDatabaseSearch = false
        goToFoundWord()
        // Space, R and T are then for the sound.
        if window.isSearchingTranscript { window.focusWaveform() }
        return true
    }

    private func goToFoundWord() {
        guard let word = transcription.search.word, let words = transcription.transcript?.words, words.indices.contains(word) else { return }
        // Rounded up: a frame earlier would still be the word before.
        let frame = Int((words[word].start * sampleRate).rounded(.up)).clamped(0, frameCount)
        placePlayhead(at: frame)
        window.waveform?.reveal(frame)
    }

    /// Then the default language is one that macOS has: "en_BE" becomes "en_GB".
    private func loadTranscriptionLanguages() async {
        await transcriptionLanguages.refresh()
        let supported = transcriptionLanguages.supported
        guard !supported.isEmpty, !supported.contains(transcriptionLanguage) else { return }
        if let locale = await Transcriber.supportedLocale(for: transcriptionLanguage), supported.contains(locale.identifier) {
            transcriptionLanguage = locale.identifier
        } else if let english = supported.first(where: { $0 == "en_US" }) ?? supported.first {
            transcriptionLanguage = english
        }
    }

    /// The names of the channels shown, when they are still the file's own: not once converted or decoded.
    var shownChannelNames: [Int: String] {
        guard !channelNames.isEmpty, let sourceChannels, settings.conversion.map(from: sourceChannels).isIdentity else { return [:] }
        return channelNames
    }

    /// What the channels heard are, once converted, or as far as their number says.
    var channelLayout: ChannelFormat? { sourceChannels.flatMap { settings.conversion.likelyLayout(from: $0) } }

    /// How many channels the sound has, before it's converted.
    var sourceChannels: Int? { multiMono?.format.channelCount ?? file?.channels }

    private func loadWaveform(from url: URL) {
        waveformTask?.cancel()
        waveformTask = Task {
            channelNames = await Task.detached { AudioMetadata.channelNames(of: url) }.value
            do {
                for try await data in WaveformData.load(url, converting: settings.conversion) where !Task.isCancelled {
                    waveform = data
                    if guardsGainFromClipping, clips { settings.gain = min(settings.gain, AudioSettings.gainBelowClipping(peak: data.peak)) }
                }
                if !Task.isCancelled {
                    guardsGainFromClipping = false
                    drawSelected()
                }
            } catch {
                if !Task.isCancelled { waveformError = "Can't read this file: \(error.localizedDescription)" }
            }
        }
    }

    var sampleRate: Double { waveform?.sampleRate ?? file.map { max(1, $0.sampleRate) } ?? 48000 }

    /// The sound shown has two channels once converted: the pan and the width apply to it.
    var canPan: Bool {
        (waveform?.channels.count ?? sourceChannels.map { settings.conversion.map(from: $0).gains.count }) == 2
    }

    /// Whether the gain pushes the loudest sample over full scale.
    /// With the clip gain line, where it's raised, the width, and the pan, which only turns a side down.
    var clips: Bool {
        guard let waveform else { return false }
        let gain = settings.linearGain, line = settings.clipGain
        // Wider, a channel gets at most that much louder: when the other is its opposite.
        if waveform.peak * Float(max(1, settings.width.amount)) * gain * line.highest <= 1 { return false }
        let sides = settings.pan.levels(channels: waveform.channels.count)
        if settings.pan.isCentered, settings.width.isNormal, line.isUnity || waveform.peak * gain * line.lowest > 1 { return true }
        let levels = line.isUnity ? nil : line.peaks(count: waveform.channels.map(\.count).max() ?? 0, length: waveform.framesPerBin)
        return waveform.channels.indices.contains { channel in
            let bins = waveform.bins(of: channel, width: settings.width), side = gain * sides[channel]
            return (0..<bins.count).contains { max(-bins[$0].low, bins[$0].high) * side * (levels?[$0] ?? 1) > 1 }
        }
    }

    var frameCount: Int {
        waveform?.frames ?? file.map { Int($0.duration * $0.sampleRate) } ?? 0
    }

    func play() {
        let start = cursor < frameCount ? cursor : 0
        guard !portions.isEmpty else { return play(Portions([start..<max(start, frameCount)])) }
        let rest = portions.from(portionsCursor ?? 0)
        play(rest.isEmpty ? portions : rest)
    }

    func play(_ portions: Portions) {
        if let url = activeAudioURL { player.play(url, portions) }
    }

    /// Return: plays again from the start of the selection, or of the sound when there is none, also while playing.
    func playFromStart() {
        if portions.isEmpty { cursor = 0 }
        portionsCursor = nil
        play()
    }

    /// ⇧Space: plays from where the sound is first heard, or from the start of the selected portions, also while playing.
    func playFromSound() {
        guard portions.isEmpty else { return playFromStart() }
        goToOnset { [self] in portions.isEmpty ? true : nil }
    }

    func togglePlayback() {
        // With an arrow held: plays from there if it was stopped before, or else stops there.
        if player.isShuttling {
            resumesAfterTape.toggle()
            return endTape()
        }
        if player.isPlaying { player.stop() } else { play() }
    }

    /// Without a selection. Playback, if any, goes on from there.
    func placePlayhead(at frame: Int) {
        let wasPlaying = player.isShuttling ? resumesAfterTape : player.isPlaying
        if player.isShuttling { player.stop() }
        portions = Portions()
        cursor = frame
        if wasPlaying { play() }
    }

    /// ⇧← and ⇧→: moves the playhead by `jumpSeconds`, through the selected portions, which are kept, or else the whole sound.
    /// Playback, if any, goes on from there, except at the end. false without a sound.
    func jump(forward: Bool) -> Bool {
        guard activeAudioURL != nil, frameCount > 0 else { return false }
        // An arrow is held: the tape has the playhead.
        guard !player.isShuttling else { return true }
        let range = portions.isEmpty ? Portions([0..<frameCount]) : portions
        let step = Int((jumpSeconds * sampleRate).rounded()) * (forward ? 1 : -1)
        let frame = range.frame(after: range.offset(of: player.position ?? restingPlayhead) + step)
        let wasPlaying = player.isPlaying
        if portions.isEmpty { cursor = frame } else { portionsCursor = frame }
        if wasPlaying { if frame < range.end ?? 0 { play() } else { player.stop() } }
        window.waveform?.reveal(frame)
        return true
    }

    // MARK: Tape

    /// ← or → went down: the sound is wound like a tape until it's released, through the selected portions or else the whole sound.
    /// The other arrow pressed meanwhile turns it back. false without a sound.
    func pressTapeKey(forward: Bool) -> Bool {
        guard let activeAudioURL, frameCount > 0 else { return false }
        tapeKeys.removeAll { $0 == forward }
        tapeKeys.append(forward)
        let from = player.position ?? restingPlayhead
        if !player.isShuttling {
            resumesAfterTape = player.isPlaying
            window.waveform?.reveal(from)
        }
        player.shuttle(activeAudioURL, portions.isEmpty ? Portions([0..<frameCount]) : portions, from: from, forward: forward)
        return true
    }

    /// With the other arrow still held, it goes that way again.
    func releaseTapeKey(forward: Bool) {
        tapeKeys.removeAll { $0 == forward }
        guard player.isShuttling else { return }
        if let other = tapeKeys.last { _ = pressTapeKey(forward: other) } else { endTape() }
    }

    /// Also when the keys can't be heard going up: another app comes in front.
    func releaseTapeKeys() {
        tapeKeys = []
        if player.isShuttling { endTape() }
    }

    /// The playhead stays where the tape is, and playback, if any, goes on from there, except at the end.
    private func endTape() {
        let frame = player.position ?? restingPlayhead
        player.stop()
        if portions.isEmpty { cursor = frame } else { portionsCursor = frame }
        if resumesAfterTape, frame < portions.end ?? frameCount { play() }
    }

    /// Stopped, also with an arrow held, the playhead staying where it is. Past the end, while effects ring out, it's as if the sound had ended by itself.
    private func pausePlayback() {
        tapeKeys = []
        resumesAfterTape = false
        guard player.isPlaying else { return }
        let frame = player.position ?? restingPlayhead
        player.stop()
        guard frame < portions.end ?? frameCount else { return }
        if portions.isEmpty { cursor = frame } else { portionsCursor = frame }
    }

    func clearPortions() {
        portions = Portions()
        cursor = 0
    }

    // MARK: Effects

    /// At the end of the chain, with its window open.
    func addEffect(_ plugin: EffectPlugin, to chain: EffectChain) {
        Task {
            do {
                try await chain.add(plugin).showWindow()
            } catch {
                alertedChain = chain
                effectError = error.localizedDescription
            }
        }
    }

    func promptEffectPreset(of chain: EffectChain) {
        alertedChain = chain
        newEffectPresetName = ""
        isSavingEffectPreset = true
    }

    func saveEffectPreset() {
        let name = newEffectPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            try effectPresets.save(EffectPreset(name: name, effects: (alertedChain ?? effects).snapshot()))
        } catch {
            effectError = "Couldn't save “\(name)”. \(error.localizedDescription)"
        }
    }

    func loadEffectPreset(_ preset: EffectPreset, into chain: EffectChain) {
        Task {
            let failures = await chain.load(preset.effects)
            guard !failures.isEmpty else { return }
            alertedChain = chain
            effectError = failures.joined(separator: "\n")
        }
    }

    func deleteEffectPreset(_ preset: EffectPreset) {
        do { try effectPresets.delete(preset) } catch { effectError = error.localizedDescription }
    }

    func revealSelectedFile() {
        reveal(selectedIDs)
    }

    func reveal(_ ids: [Int64]) {
        guard !ids.isEmpty else { return }
        // Finder opens a window per folder.
        let files = (try? store.files(ids.prefix(50))) ?? []
        if !files.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(files.map(\.url)) }
    }

    // MARK: Spotting

    var isSpotting: Bool {
        if case .sending = spotStatus { true } else { false }
    }

    /// Sends the selected files, after a confirmation when there are many: ⌘A then S is quickly typed.
    func spot() {
        guard !selectedIDs.isEmpty, !isSpotting else { return }
        if selectedIDs.count > 5 { isConfirmingSpot = true } else { spotSelectedFiles() }
    }

    func spotSelectedFiles() { spotSelectedFiles(warning: warnsAboutChannels) }
    func spotDespiteShortage() { spotSelectedFiles(warning: false) }

    /// With `warning`, stops to ask when the selected tracks can't take all the channels.
    private func spotSelectedFiles(warning: Bool) {
        guard !selectedIDs.isEmpty, !isSpotting else { return }
        player.stop()
        statusTask?.cancel()
        let ids = selectedIDs
        // The channels of one sound, put together.
        let group = multiMono.flatMap { $0.ids == Set(ids) ? $0 : nil }
        if group != nil, activeAudioURL == nil { return }
        // Portions only make sense for the file they were made on.
        let portions = ids == [file?.id] || group != nil ? portions : Portions()
        let settings: AudioSettings, soloLabel: String?
        do {
            (settings, soloLabel) = try sentSettings()
        } catch {
            spotStatus = .failed(error.localizedDescription)
            return
        }
        let shownID = soloLabel == nil ? nil : file?.id
        let shownSpottedChannels = settings.spottedChannels.isEmpty ? nil : sourceChannels.map(settings.channelCount(from:)) ?? settings.spottedChannels.count
        let (rate, placement, target) = (sampleRate, portionPlacement, spotTarget)
        spotStatus = .sending(done: 0, of: group != nil ? max(1, portions.count) : max(ids.count, portions.count))
        let combined = activeAudioURL
        spotTask = Task {
            do {
                let files = Dictionary(uniqueKeysWithValues: try store.files(ids).map { ($0.id, $0) })
                let selected = ids.compactMap { files[$0] }
                let sounds = soloLabel != nil && group != nil ? [] : group.map { [($0.name, $0.format.channelCount)] } ?? selected.filter { $0.id != shownID }.map { ($0.name, $0.channels) }
                if warning {
                    let tracks = try await target.selectedTracks()
                    let shownShortage = shownSpottedChannels.flatMap { count -> ChannelShortage? in
                        guard count > 1 else { return nil }
                        let name = group?.name ?? selected.first(where: { $0.id == shownID })?.name
                        return name.flatMap { ChannelShortage(files: [($0, count)], tracks: tracks) }
                    }
                    if let shortage = ChannelShortage(files: sounds, format: settings.format, tracks: tracks) ?? shownShortage {
                        channelShortage = shortage
                        isShowingChannelShortage = true
                        spotStatus = .idle
                        return
                    }
                }
                let jobs = jobs(selected, group: group.flatMap { group in combined.map { (group, $0) } }, settings: settings, soloLabel: soloLabel,
                                     portions: portions, sampleRate: rate, placement: placement)
                let journal = SpottedFilesJournal()
                // Also what was sent before an error: the session has it.
                defer { spottedFiles.add(journal.urls, for: target) }
                let tracks = try await SpottedFilesJournal.$current.withValue(journal) {
                    try await target.spot(jobs) { [weak self] in await self?.spotAdvanced($0, of: jobs.count) }
                }
                let destination = tracks.isEmpty ? target.title : tracks.count == 1 ? "“\(tracks[0].name)”" : "\(tracks.count) tracks"
                spotStatus = .done(jobs.count == 1 ? "Sent to \(destination)" : "\(jobs.count) \(portions.isEmpty ? "sounds" : "portions") sent to \(destination)")
            } catch {
                spotFailed(error)
            }
            statusTask = Task {
                try? await Task.sleep(for: .seconds(6))
                if !Task.isCancelled { spotStatus = .idle }
            }
        }
    }

    /// The settings as they are now, for what is sent, and what the soloed channels add to the name of the sound shown's clips.
    /// The soloed channels are the shown sound's: `spotSettings` takes them away from the others.
    private func sentSettings() throws -> (AudioSettings, soloLabel: String?) {
        var settings = settings
        settings.spottedChannels = spotsSoloedChannel && !isMonoShown ? soloChannels.sorted() : []
        let soloLabel = settings.spottedChannels.isEmpty ? nil : settings.spottedChannels.map(clipLabel(ofChannel:)).joined(separator: "_")
        // As they are now: changing them while it's sent changes nothing.
        settings.effects = try effects.snapshot().filter { !$0.isBypassed }
        return (settings, soloLabel)
    }

    /// The clips: one per portion of each file, or one for the channels of a multi-mono group put together.
    private func jobs(_ selected: [SoundFile], group: (MultiMonoGroup, combined: URL)?, settings: AudioSettings, soloLabel: String?,
                           portions: Portions, sampleRate: Double, placement: PortionPlacement) -> [SpotJob] {
        if let (group, combined) = group {
            var job = SpotJob(file: combined, settings: settings, description: group.files.lazy.compactMap { $0?.description }.first { !$0.isEmpty } ?? "")
            job.name = group.name + (soloLabel.map { "_" + $0 } ?? "")
            return job.split(into: portions, sampleRate: sampleRate, placement: placement)
        }
        let shownID = soloLabel == nil ? nil : file?.id
        return selected.flatMap {
            var job = SpotJob(file: $0.url, settings: spotSettings(settings, id: $0.id, name: $0.name, channels: $0.channels, url: $0.url), description: $0.description)
            if $0.id == shownID, let soloLabel { job.name += "_" + soloLabel }
            return job.split(into: portions, sampleRate: sampleRate, placement: placement)
        }
    }

    /// The settings shown are those of the file being listened to. The others have their own layout, and with "Auto decode MS", are decoded
    /// or not by their own name.
    private func spotSettings(_ settings: AudioSettings, id: Int64, name: String, channels: Int, url: URL) -> AudioSettings {
        guard id != file?.id else { return settings }
        var settings = settings
        settings.spottedChannels = []
        if autoDecodesMS { settings.decodesMS = channels == 2 && MidSideName.matches(name) }
        settings.sourceLayout = SourceLayout.detect(url, name: name)
        // Drawn on the sound shown only.
        settings.clipGain = ClipGain()
        settings.pitchLine = PitchLine()
        settings.pan = StereoPan()
        settings.width = StereoWidth()
        return settings
    }

    /// What the soloed channel adds to the name of its clip: the recorder's name for it, its speaker, or its number. "Rain_MixL", "Rain_Ls", "Rain_ch3".
    private func clipLabel(ofChannel channel: Int) -> String {
        if let name = shownChannelNames[channel] { return name }
        guard let sourceChannels else { return "ch\(channel + 1)" }
        let count = settings.conversion.map(from: sourceChannels).gains.count
        // As on the badges: without a conversion or a known layout, three to five channels can be anything.
        let layout = settings.conversion.layout(from: sourceChannels) ?? [ChannelFormat.stereo, .surround51].first { $0.channelCount == count }
        guard let layout, layout.channelCount == count, layout.speakers.indices.contains(channel) || layout.ambisonicOrder != nil else { return "ch\(channel + 1)" }
        return layout.shortTitle(ofChannel: channel)
    }

    func stopSpotting() { spotTask?.cancel() }

    // MARK: Sampler

    /// The sampler takes over: the sound of this window pauses where it is, so that both aren't heard together. Space goes on from there.
    private func showSampler() {
        pausePlayback()
        window.showSampler()
    }

    /// The selected sounds, or the selected portions of the sound shown, each in the first free track of the sampler, whose window comes to the front.
    /// Several portions go on one track, with the whole sound, as its regions (`SamplerModel.sendsRegions`).
    /// `track`: rather in that one, in place of its sound (`SamplerModel.load`).
    /// They are sent as they'd be spotted: with the gain, the pitch, the effects… of the main window.
    /// `skipsSent`: not what was just sent, as long as it's still there.
    func sendToSampler(to track: Int? = nil, skipsSent: Bool = false) {
        guard !selectedIDs.isEmpty else { return showSampler() }
        guard !isSpotting else { return }
        statusTask?.cancel()
        do {
            let jobs = try samplerJobs()
            if skipsSent, let lastSent, lastSent.jobs == jobs, lastSent.sounds.allSatisfy({ sampler.tracks[$0.key].loadID == $0.value }) {
                return showSampler()
            }
            let tracks = sampler.load(jobs, to: track)
            lastSent = (jobs, Dictionary(uniqueKeysWithValues: tracks.map { ($0, sampler.tracks[$0].loadID) }))
            if tracks.isEmpty, !jobs.isEmpty {
                spotStatus = .failed("The tracks of the sampler are all taken: clear one.")
            } else if tracks.count < jobs.count {
                spotStatus = .failed("Only \(tracks.count) sent: the tracks of the sampler are all taken.")
            } else if let first = tracks.first {
                let regions = jobs[0].portions.isEmpty ? "" : " with \(min(jobs[0].portions.count, SamplerPortionDraw.most)) regions"
                spotStatus = .done(tracks.count == 1 ? "Sent to the sampler, \(sampler.title(ofStrip: first).lowercased())\(regions)" : "\(tracks.count) sent to the sampler")
            }
        } catch { spotStatus = .failed(error.localizedDescription) }
        showSampler()
        statusTask = Task {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { spotStatus = .idle }
        }
    }

    /// "Sampler": opens it, with what is selected when that was asked for in the settings.
    func openSampler() {
        guard sampler.sendsWhenOpened, !selectedIDs.isEmpty, !isSpotting else { return showSampler() }
        sendToSampler(skipsSent: true)
    }

    /// To the track chosen in the menu. Asks first when it already has a sound.
    func chooseSamplerTrack(_ strip: Int) {
        guard !sampler.tracks[strip].isFree else { return sendToSampler(to: strip) }
        replacedStrip = strip
        isConfirmingReplacement = true
    }

    private func samplerJobs() throws -> [SpotJob] {
        let ids = selectedIDs
        let group = multiMono.flatMap { $0.ids == Set(ids) ? $0 : nil }
        let portions = ids == [file?.id] || group != nil ? portions : Portions()
        let (settings, soloLabel) = try sentSettings()
        if group != nil, activeAudioURL == nil { throw SamplerError.notLoaded }
        // Not thousands of them: more than there are tracks, to say that they don't all fit.
        let files = Dictionary(uniqueKeysWithValues: try store.files(ids.prefix(SamplerModel.mostSounds)).map { ($0.id, $0) })
        // Several portions stay together, unless they're too far apart for one track.
        let areRegions = sampler.sendsRegions && portions.count > 1 && settings.playedLength(of: portions.start!..<portions.end!) <= SampleData.longest * sampleRate
        var jobs = jobs(ids.compactMap { files[$0] }, group: group.flatMap { group in activeAudioURL.map { (group, $0) } }, settings: settings, soloLabel: soloLabel,
                        portions: areRegions ? Portions() : portions, sampleRate: sampleRate, placement: .attached)
        if areRegions { for index in jobs.indices { jobs[index].portions = portions } }
        return jobs
    }

    private func spotFailed(_ error: any Error) {
        var message = error is CancellationError || Task.isCancelled ? "Stopped." : error.localizedDescription
        if case .sending(let done, let count) = spotStatus, count > 1 { message = "Sent \(done) of \(count). \(message)" }
        spotStatus = .failed(message)
        if let setup = (error as? LiveError)?.setup ?? (error as? ReaperError)?.setup ?? (error as? CubaseError)?.setup ?? (error as? LogicError)?.setup ?? (error as? ResolveError)?.setup ?? (error as? PremiereError)?.setup ?? (error as? SoundCraftError)?.setup {
            spotSetup = setup
            isShowingSpotSetup = true
        }
    }

    private func spotAdvanced(_ done: Int, of count: Int) {
        if case .sending = spotStatus { spotStatus = .sending(done: done, of: count) }
    }
}

extension AppModel: EditRecorder {
    func beginEdit() {
        if editDepth == 0 { editStart = soundEdits }
        editDepth += 1
    }

    func endEdit() {
        guard editDepth > 0 else { return }
        editDepth -= 1
        guard editDepth == 0, let start = editStart else { return }
        editStart = nil
        record(from: start)
    }
}
