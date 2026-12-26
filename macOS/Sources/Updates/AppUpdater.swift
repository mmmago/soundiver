import AppKit
import Observation

/// Looks for a newer version as the app opens, then once a day, and installs it when the user says so.
@MainActor @Observable final class AppUpdater {
    enum Phase: Equatable {
        case offered
        /// From 0 to 1.
        case downloading(Double)
        case installing
        case failed(String)
    }

    /// What is offered: its sheet is open.
    private(set) var update: AppUpdate?
    private(set) var phase = Phase.offered
    /// The answer to "Check for Updates…" when there's nothing to install.
    var answer: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    private static let folder = AppIdentity.temporaryFolder.appending(path: "Update", directoryHint: .isDirectory)

    init(update: AppUpdate? = nil, phase: Phase = .offered) {
        self.update = update
        self.phase = phase
    }

    /// Until it's cancelled. Without the Internet, it looks again an hour later.
    func watch() async {
        while !Task.isCancelled {
            let isDone = (try? await look()) != nil
            try? await Task.sleep(for: .seconds(isDone ? 86_400 : 3600))
        }
    }

    /// From the menu: it always answers.
    func check() {
        Task {
            do {
                try await look()
                if update == nil { answer = "Soundiver \(AboutWindowView.currentVersion) is the latest version." }
            } catch {
                answer = "The releases of Soundiver can't be read. \(error.localizedDescription)"
            }
        }
    }

    private func look() async throws {
        // One that is there stays, whatever it's doing.
        guard update == nil else { return }
        let found = try AppUpdate.newest(in: await FileDownload.data(from: AppUpdate.feed), after: AboutWindowView.currentVersion, suffix: UpdateInstaller.suffix)
        guard update == nil else { return }
        if found == nil { try? FileManager.default.removeItem(at: Self.folder) }
        phase = .offered
        update = found
    }

    func install() {
        guard let update, task == nil else { return }
        phase = .downloading(0)
        task = Task {
            defer { task = nil }
            do {
                if let problem = UpdateInstaller.problem { throw ParakeetError(errorDescription: problem) }
                let file = Self.folder.appending(path: update.file.lastPathComponent)
                try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                try await FileDownload.fetch(update.file, to: file, length: update.length, sha256: update.sha256) { there in
                    let progress = Double(there) / Double(update.length)
                    Task { @MainActor in
                        // Those that come late say less, or come after the end.
                        if case .downloading(let shown) = self.phase, progress > shown { self.phase = .downloading(progress) }
                    }
                }
                try Task.checkCancellation()
                phase = .installing
                try await UpdateInstaller.install(file, update)
                // With a sheet open, macOS doesn't let an app quit.
                self.update = nil
                try? await Task.sleep(for: .milliseconds(500))
                NSApp.terminate(nil)
            } catch is CancellationError {
                phase = .offered
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    /// What was downloaded stays: it goes on from there.
    func stop() { task?.cancel() }

    /// It's offered again the next time.
    func later() {
        guard phase != .installing else { return }
        stop()
        update = nil
    }
}
