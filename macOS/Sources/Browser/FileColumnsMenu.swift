import SwiftUI

/// The panel of the header's button: presets of columns, the user's own included, then each column.
struct FileColumnsMenu: View {
    @Bindable var model: AppModel
    @State private var search = ""
    @State private var newName = ""

    private static let grid = [GridItem(.flexible(), spacing: 8, alignment: .leading), GridItem(.flexible(), spacing: 8, alignment: .leading)]

    var body: some View {
        VStack(spacing: 0) {
            presets
                .padding(12)
            Divider()
            columns
            Divider()
            Text("Drag a title of the list to change its place. A column that is only in the files fills in as they're read, the first time.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
        }
        .frame(width: 400, height: 560)
    }

    private var presets: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Presets")
                .font(.headline)
            LazyVGrid(columns: Self.grid, alignment: .leading, spacing: 4) {
                ForEach(model.fileColumns.allPresets) { preset in
                    FileColumnPresetRow(preset: preset, isShown: model.fileColumns.isShown(preset)) {
                        model.fileColumns.show(preset)
                    } remove: {
                        model.fileColumns.removePreset(preset)
                    }
                }
            }
            HStack(spacing: 6) {
                TextField("Name of a new preset", text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(save)
                Button(replaced == nil ? "Save" : "Replace", action: save)
                    .buttonStyle(BarButtonStyle())
                    .disabled(!FileColumnChoices.canSave(as: newName))
                    .help(replaced == nil ? "Keep the columns shown as a preset" : "Put the columns shown in place of those of “\(replaced ?? "")”")
            }
        }
    }

    /// The user's preset that has the name typed.
    private var replaced: String? {
        let name = newName.trimmingCharacters(in: .whitespaces)
        return model.fileColumns.presets.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.name
    }

    private func save() {
        guard FileColumnChoices.canSave(as: newName) else { return }
        model.fileColumns.savePreset(as: newName)
        newName = ""
    }

    private var columns: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Columns")
                    .font(.headline)
                Spacer()
                TextField("Search", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 160)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(FileColumnGroup.allCases) { group in
                        let found = found(in: group)
                        if !found.isEmpty {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(group.rawValue)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                LazyVGrid(columns: Self.grid, alignment: .leading, spacing: 5) {
                                    ForEach(found) { column in
                                        Toggle(column.longTitle, isOn: shown(column))
                                            .toggleStyle(.checkbox)
                                            .disabled(column == .name)
                                            .help(column == .name ? "The names are always shown" : column.help)
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
    }

    private func found(in group: FileColumnGroup) -> [FileColumn] {
        let text = search.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? group.columns : group.columns.filter { $0.longTitle.localizedStandardContains(text) || $0.help.localizedStandardContains(text) }
    }

    private func shown(_ column: FileColumn) -> Binding<Bool> {
        Binding { model.fileColumns.isShown(column) } set: { model.fileColumns.set(column, shown: $0) }
    }
}
