import SwiftUI

/// The folders left out of a database, to bring them back.
struct ExcludedFoldersSheet: View {
    let model: AppModel
    let database: SoundDatabase
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Folders left out of “\(database.name)”")
                    .font(.headline)
                Text("Brought back, a folder is read again.")
                    .foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(database.excluded.paths, id: \.self) { path in
                        HStack {
                            Text(path)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(path)
                            Spacer()
                            Button("Bring Back") { model.include(path, in: database) }
                                .buttonStyle(BarButtonStyle())
                        }
                    }
                }
            }
            .frame(maxHeight: 260)
            .fixedSize(horizontal: false, vertical: database.excluded.paths.count < 8)
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(BarButtonStyle(isOn: true))
            }
        }
        .padding(20)
        .frame(width: 420)
        .onChange(of: database.excluded.isEmpty) { if database.excluded.isEmpty { dismiss() } }
    }
}
