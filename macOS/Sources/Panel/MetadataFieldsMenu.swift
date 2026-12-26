import SwiftUI

/// The "…" of the panel: which metadata are shown, dragged to change their order.
struct MetadataFieldsMenu: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Metadata Shown")
                    .font(.headline)
                Spacer()
                Button("Show All") { setAll(true) }
                    .buttonStyle(BarButtonStyle())
                Button("Reset") { model.metadataFields = MetadataFieldChoices() }
                    .buttonStyle(BarButtonStyle())
                    .help("The metadata shown at first, in their first order")
            }
            .padding(12)
            Divider()
            List {
                ForEach(model.metadataFields.order) { field in
                    HStack(spacing: 8) {
                        Toggle(isOn: shown(field)) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(field.title)
                                if !field.help.isEmpty {
                                    Text(field.help)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }
                        }
                        .toggleStyle(.checkbox)
                        Spacer(minLength: 0)
                        Image(systemName: "line.3.horizontal")
                            .foregroundStyle(.tertiary)
                            .help("Drag to change the order")
                            .accessibilityHidden(true)
                    }
                    .padding(.vertical, 2)
                }
                .onMove { model.metadataFields.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            Divider()
            Text("Drag a line to change its place. Lines without a value for the sound shown are left out.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
        }
        .frame(width: 330, height: 460)
    }

    private func shown(_ field: MetadataField) -> Binding<Bool> {
        Binding { model.metadataFields.isShown(field) } set: { model.metadataFields.set(field, shown: $0) }
    }

    private func setAll(_ isShown: Bool) {
        var choices = model.metadataFields
        for field in MetadataField.allCases { choices.set(field, shown: isShown) }
        model.metadataFields = choices
    }
}
