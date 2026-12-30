import SwiftUI

/// Under the list of effects while new ones are read. A view of its own: only it is made again after each one, not the list.
struct EffectScanRow: View {
    let catalog: EffectCatalog

    var body: some View {
        if let scan = catalog.scan {
            Divider()
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Reading new plugins: \(scan.done) of \(scan.total)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
    }
}
