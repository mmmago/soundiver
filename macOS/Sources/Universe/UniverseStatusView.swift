import SwiftUI

/// Top of the universe: how far the listening is, or how many sounds are shown.
struct UniverseStatusView: View {
    let universe: UniverseModel

    var body: some View {
        HStack(spacing: 8) {
            if universe.isLayingOut {
                ProgressView().controlSize(.small)
                Text("Placing the sounds…")
            } else if universe.isListening, !universe.progress.isComplete {
                ProgressView(value: universe.progress.fraction)
                    .frame(width: 90)
                Text("Listening: \(universe.progress.done) of \(universe.progress.total)")
                    .monospacedDigit()
            } else if let map = universe.map {
                Text("^[\(map.count) sound](inflect: true)")
                    .monospacedDigit()
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: .capsule)
        .opacity(universe.map == nil && !universe.isLayingOut && !universe.isListening ? 0 : 1)
    }
}
