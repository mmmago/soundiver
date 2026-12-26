import SwiftUI

struct SpotStatusView: View {
    let model: AppModel

    var body: some View {
        Group {
            switch model.spotStatus {
            case .idle:
                if model.player.isPitching {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Changing the pitch…").foregroundStyle(.secondary)
                    }
                } else if let error = model.player.error {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
            case .sending(let done, let count):
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(count == 1 ? "Sending…" : "Sending \(min(done + 1, count)) of \(count)…").foregroundStyle(.secondary)
                }
            case .done(let message):
                Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).help(message)
            }
        }
        .lineLimit(1)
        .layoutPriority(2)
    }
}
