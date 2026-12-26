import SwiftUI

/// A line of the "Metadata" pane: its name above, its value under it, which can be selected and copied.
struct MetadataRow: View {
    let field: MetadataField
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(field.title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(field == .path || field == .chunks || field == .timecode ? .callout.monospaced() : .callout)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
