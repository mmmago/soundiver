import SwiftUI

/// A newer version is there: what it brings, and "Install and Relaunch".
struct UpdateSheet: View {
    let model: AppModel
    let updater: AppUpdater
    let update: AppUpdate

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                if let icon = NSApp.applicationIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 52, height: 52)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Soundiver \(update.version) is available")
                        .font(.title3.bold())
                    Text("You have version \(AboutWindowView.currentVersion).")
                        .foregroundStyle(.secondary)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(update.releases) { release in
                        ReleaseNotesRow(release: release, isLast: release.id == update.releases.last?.id)
                    }
                }
                .padding(16)
            }
            .frame(height: 230)
            .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 8))
            // As high whatever it says: nothing moves.
            state
                .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 34, alignment: .leading)
            HStack(spacing: 10) {
                Spacer()
                Button(isDownloading ? "Stop" : "Later") { if isDownloading { updater.stop() } else { updater.later() } }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(BarButtonStyle())
                    .disabled(updater.phase == .installing)
                Button("Install and Relaunch", action: updater.install)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(BarButtonStyle(isOn: true))
                    .disabled(isDownloading || updater.phase == .installing)
            }
        }
        .padding(24)
        .frame(width: 500)
    }

    private var isDownloading: Bool { if case .downloading = updater.phase { true } else { false } }

    @ViewBuilder private var state: some View {
        switch updater.phase {
        case .offered:
            Text(note).foregroundStyle(.secondary).font(.callout)
        case .downloading(let progress):
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: progress)
                Text("Downloading: \(size(Int64(progress * Double(update.length)))) of \(size(update.length))")
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
        case .installing:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Installing…").foregroundStyle(.secondary)
            }
        case .failed(let problem):
            Label(problem, systemImage: "exclamationmark.triangle.fill")
                .font(.callout).foregroundStyle(.orange).lineLimit(2).help(problem)
        }
    }

    /// The sampler starts empty each time the app is opened.
    private var note: String {
        [model.sampler.tracks.contains { $0.sample != nil } ? "The sounds in the sampler aren't kept." : nil, UpdateInstaller.note].compactMap(\.self).joined(separator: " ")
    }

    private func size(_ length: Int64) -> String { ByteCountFormatter.string(fromByteCount: length, countStyle: .file) }
}
