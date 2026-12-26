import Foundation
import Observation
import SoundiverKit
import Synchronization

/// What transcribes: there is only Parakeet, which knows all of its languages at once and finds the one that is spoken. For the rest of the app, it's a
/// language to download (`TranscriptionEngine.parakeetLanguage`).
@MainActor @Observable
final class TranscriptionLanguages {
    /// macOS's.
    let supported: [String] = []
    private(set) var installed: Set<String> = []
    /// How far the download is, from 0 to 1.
    private(set) var downloads: [String: Double] = [:]
    @ObservationIgnored private var downloadTask: Task<Bool, Never>?
    private(set) var isLoaded = false
    var error: String?
    /// Told when it has been downloaded.
    @ObservationIgnored var downloaded: (String) -> Void = { _ in }

    var installedSupported: [String] { [] }

    nonisolated static func name(of identifier: String) -> String {
        if TranscriptionEngine(language: identifier) == .parakeet { return TranscriptionEngine.parakeet.title }
        return Locale(identifier: "en").localizedString(forIdentifier: identifier) ?? identifier
    }

    func refresh() async {
        installed = ParakeetModel.isInstalled ? [TranscriptionEngine.parakeetLanguage] : []
        isLoaded = true
    }

    /// Whether it's then on this PC.
    @discardableResult
    func download(_ identifier: String) -> Task<Bool, Never> {
        if let downloadTask { return downloadTask }
        downloads[identifier] = 0
        error = nil
        let task = Task {
            let fraction = Mutex(0.0)
            let watcher = Task {
                while !Task.isCancelled {
                    downloads[identifier] = fraction.withLock { $0 }
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
            defer {
                watcher.cancel()
                downloads[identifier] = nil
                downloadTask = nil
            }
            do {
                try await ParakeetModel.install { done in fraction.withLock { $0 = done } }
                await refresh()
                downloaded(identifier)
                return true
            } catch {
                if !(error is CancellationError) { self.error = "Couldn't download Parakeet. \(error.localizedDescription)" }
                await refresh()
                return false
            }
        }
        downloadTask = task
        return task
    }

    /// What is already there is kept for the next time.
    func stopDownload(_ identifier: String) { downloadTask?.cancel() }

    /// Its files are deleted.
    func removeParakeet() {
        Parakeet.shared.release(ifStill: nil)
        do {
            try ParakeetModel.remove()
            error = nil
        } catch { self.error = "Couldn't remove Parakeet. \(error.localizedDescription)" }
        Task { await refresh() }
    }
}
