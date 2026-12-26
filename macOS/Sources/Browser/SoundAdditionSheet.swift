import SwiftUI

/// After a scan that found new sounds: offers to categorize them.
struct SoundAdditionSheet: View {
    let model: AppModel
    let addition: SoundAddition

    private var database: String { model.databases.first { $0.id == addition.databaseID }?.name ?? "" }

    var body: some View {
        VStack(spacing: 16) {
            CategorySymbolCarousel()
            VStack(spacing: 6) {
                Text(addition.title(database: database))
                    .font(.headline)
                Text(addition.question)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Later") { model.dismiss(addition) }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(BarButtonStyle())
                Button("Categorize Automatically") { model.categorize(addition) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(BarButtonStyle(isOn: true))
                    .help("Gives them a category from their description, name and folder.")
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 380)
    }
}
