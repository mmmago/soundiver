import SwiftUI

/// A preset of the sampler: a click loads it. While the mouse is over it, it can be shared or thrown away, which asks for a second click.
struct SamplerPresetRow: View {
    let model: AppModel
    let name: String
    let load: () -> Void
    @State private var isHovered = false
    @State private var isDeleting = false
    /// While it's being renamed.
    @State private var newName: String?
    @FocusState private var isRenaming: Bool

    private var file: URL { model.samplerPresets.url(of: name) }

    var body: some View {
        let isCurrent = model.samplerPresets.current == name
        HStack(spacing: 6) {
            if let newName {
                TextField("Name", text: Binding { newName } set: { self.newName = $0 })
                    .textFieldStyle(.plain)
                    .focused($isRenaming)
                    .onSubmit { rename(to: newName) }
                    .onExitCommand { self.newName = nil }
                    .onAppear { isRenaming = true }
                    .onChange(of: isRenaming) { if !isRenaming { self.newName = nil } }
            } else {
                Button(action: load) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).opacity(isCurrent ? 1 : 0)
                        Text(name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(.rect)
                }
                .help("Set the whole sampler as in “\(name)”. The sounds stay.")
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
                HStack(spacing: 6) {
                    ShareLink(item: file) { Image(systemName: "square.and.arrow.up").font(.system(size: 11)).frame(width: 18, height: 20).contentShape(.rect) }
                        .help("Share it")
                        .accessibilityLabel("Share “\(name)”")
                    Button { if isDeleting { model.deleteSamplerPreset(name) } else { isDeleting = true } } label: {
                        if isDeleting {
                            Text("Delete?").font(.caption).foregroundStyle(.red)
                        } else {
                            Image(systemName: "trash").font(.system(size: 11)).frame(width: 18, height: 20).contentShape(.rect)
                        }
                    }
                    .help("Move it to the Trash")
                    .accessibilityLabel("Delete “\(name)”")
                }
                .foregroundStyle(.secondary)
                .opacity(isHovered ? 1 : 0)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .background(isHovered ? AnyShapeStyle(.tint.opacity(0.2)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 5))
        .onHover {
            isHovered = $0
            if !$0 { isDeleting = false }
        }
        .contextMenu {
            Button("Load", action: load)
            Button("Rename") { newName = name }
            Divider()
            ShareLink("Share…", item: file)
            Button("Export…") { model.exportSamplerPreset(name) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            Divider()
            Button("Move to Trash", role: .destructive) { model.deleteSamplerPreset(name) }
        }
    }

    private func rename(to new: String) {
        newName = nil
        model.renameSamplerPreset(name, to: new)
    }
}
