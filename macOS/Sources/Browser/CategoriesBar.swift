import SwiftUI

/// Under the local categories: makes one, or lets Soundiver sort the sounds.
struct CategoriesBar: View {
    let model: AppModel
    @State private var isConfirmingRemoval = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.isCategorizing {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Categorizing…").foregroundStyle(.secondary)
                }
            } else {
                Button(action: model.categorizeAutomatically) {
                    Label {
                        Text("Categorize Automatically")
                    } icon: {
                        // As wide as the plus below, so that the titles line up.
                        Image(systemName: "wand.and.sparkles").imageScale(.small).frame(width: 12)
                    }
                }
                .disabled(model.databases.isEmpty)
                .help("Gives a category to the sounds that have none, from their description, name and folder. Your own choices are kept.")
                .contextMenu { removeButton }
            }
            HStack {
                Button("New Category…", systemImage: "plus") { model.promptNewCategory() }
                Spacer()
                Menu("More", systemImage: "ellipsis.circle") { removeButton }
                    .labelStyle(.iconOnly)
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
            }
        }
        .labelStyle(.titleAndIcon)
        .buttonStyle(SidebarButtonStyle())
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .confirmationDialog("Remove the automatic categories?", isPresented: $isConfirmingRemoval) {
            Button("Remove", role: .destructive, action: model.removeAutomaticCategories)
        } message: {
            Text("The sounds you put in a category yourself stay there.")
        }
    }

    private var removeButton: some View {
        Button("Remove Automatic Categories…") { isConfirmingRemoval = true }
            .disabled(model.isCategorizing || !model.categories.contains { $0.builtInKey != nil })
    }
}
