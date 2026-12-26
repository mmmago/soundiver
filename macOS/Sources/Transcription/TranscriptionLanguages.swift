import Foundation
import Observation
import Speech
import Synchronization

/// The languages macOS can transcribe, which are on this Mac, and those being downloaded.
/// macOS keeps them for every app: Soundiver only asks for one ("reserves" it), and gives it back when it's removed.
/// Parakeet is installed and removed here too, as one more language (`TranscriptionEngine.parakeetLanguage`), which isn't among macOS's.
@MainActor @Observable
final class TranscriptionLanguages {
    /// macOS's: their identifiers, "fr_BE", in the order of their names.
    private(set) var supported: [String] = []
    /// With Parakeet's, when it's there.
    private(set) var installed: Set<String> = []
    /// Those Soundiver asked for: only these can be removed here. The others came with macOS or another app.
    private(set) var reserved: Set<String> = []
    /// Only macOS's dictation has them (Dutch, Polish…): its words may be less precise on long recordings.
    private(set) var dictationOnly: Set<String> = []
    /// How far each download is, from 0 to 1.
    private(set) var downloads: [String: Double] = [:]
    @ObservationIgnored private var downloadTasks: [String: Task<Bool, Never>] = [:]
    private(set) var isLoaded = false
    var error: String?
    /// Told when a language has been downloaded.
    @ObservationIgnored var downloaded: (String) -> Void = { _ in }

    /// How many Soundiver can ask for at a time.
    var maximumReserved: Int { if #available(macOS 26, *) { AssetInventory.maximumReservedLocales } else { 0 } }

    var installedSupported: [String] { supported.filter(installed.contains) }

    /// "French (Belgium)", in the app's language.
    nonisolated static func name(of identifier: String) -> String {
        if TranscriptionEngine(language: identifier) == .parakeet { return TranscriptionEngine.parakeet.title }
        let display = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        return display.localizedString(forIdentifier: identifier) ?? identifier
    }

    /// Before macOS 26, there is only Parakeet.
    func refresh() async {
        let parakeet: Set = ParakeetModel.isInstalled ? [TranscriptionEngine.parakeetLanguage] : []
        guard #available(macOS 26, *) else {
            installed = parakeet
            isLoaded = true
            return
        }
        let (supported, installed, dictationOnly) = await TranscriptionModule.languages()
        let reserved = await AssetInventory.reservedLocales.map(\.identifier)
        self.supported = supported.sorted { Self.name(of: $0).localizedStandardCompare(Self.name(of: $1)) == .orderedAscending }
        self.installed = installed.union(parakeet)
        self.dictationOnly = dictationOnly
        self.reserved = Set(reserved)
        isLoaded = true
    }

    /// Whether it's then on this Mac.
    @discardableResult
    func download(_ identifier: String) -> Task<Bool, Never> {
        if let task = downloadTasks[identifier] { return task }
        downloads[identifier] = 0
        error = nil
        let task = Task {
            defer {
                downloads[identifier] = nil
                downloadTasks[identifier] = nil
            }
            do {
                switch TranscriptionEngine(language: identifier) {
                case .macOS: try await downloadLanguage(identifier)
                case .parakeet: try await installParakeet()
                }
                await refresh()
                downloaded(identifier)
                return true
            } catch is CancellationError {
                return false
            } catch {
                self.error = "Couldn't download \(Self.name(of: identifier)). \(error.localizedDescription)"
                await refresh()
                return false
            }
        }
        downloadTasks[identifier] = task
        return task
    }

    private func downloadLanguage(_ identifier: String) async throws {
        guard #available(macOS 26, *) else { throw TranscriptionError.needsNewerMacOS }
        try await AssetInventory.reserve(locale: Locale(identifier: identifier))
        guard let recognizer = await TranscriptionModule.make(for: identifier) else { throw TranscriptionError.unsupported(identifier) }
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [recognizer.module]) else { return }
        try await watching(identifier, progress: { request.progress.fractionCompleted }) { try await request.downloadAndInstall() }
    }

    private func installParakeet() async throws {
        let fraction = Mutex(0.0)
        try await watching(TranscriptionEngine.parakeetLanguage, progress: { fraction.withLock { $0 } }) {
            try await ParakeetModel.install { done in fraction.withLock { $0 = done } }
        }
    }

    /// Shows how far a download is, a few times a second.
    private func watching(_ identifier: String, progress: @escaping () -> Double, _ download: () async throws -> Void) async throws {
        let watcher = Task {
            while !Task.isCancelled {
                downloads[identifier] = progress()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        defer { watcher.cancel() }
        try await download()
    }

    /// What is already there is kept for the next time.
    func stopDownload(_ identifier: String) { downloadTasks[identifier]?.cancel() }

    /// Its files are deleted.
    func removeParakeet() {
        Parakeet.shared.release(ifStill: nil)
        do {
            try ParakeetModel.remove()
            error = nil
        } catch { self.error = "Couldn't remove Parakeet. \(error.localizedDescription)" }
        Task { await refresh() }
    }

    /// One of macOS's, which removes it once no app needs it.
    func remove(_ identifier: String) {
        guard #available(macOS 26, *) else { return }
        Task {
            await AssetInventory.release(reservedLocale: Locale(identifier: identifier))
            await refresh()
        }
    }
}
