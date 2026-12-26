import SwiftUI

/// The "…" of the panel's "Libraries": every manufacturer and library of the sidebar's database (of every one under "Local sounds"), unticked to be left out of its list
/// (`HiddenLibraries`). Their sounds stay in the file list.
struct LibrariesShownMenu: View {
    @Bindable var model: AppModel
    @State private var tree: [Int64: [LibraryNode]]?
    @State private var filter = SidebarFilter()
    /// The manufacturers opened by hand.
    @State private var expanded: Set<LibraryFilter> = []

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Libraries Shown")
                    .font(.headline)
                Spacer()
                Button("Show All") { model.hiddenLibraries = HiddenLibraries() }
                    .buttonStyle(BarButtonStyle())
                    .disabled(model.hiddenLibraries.isEmpty)
            }
            .padding(12)
            SidebarFilterField(prompt: "Search Libraries", text: $filter.text)
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            Divider()
            if let tree {
                let sections = sections(of: tree)
                List {
                    ForEach(sections, id: \.database.id) { section in
                        Section(section.database.name) {
                            ForEach(section.manufacturers) { manufacturer in
                                if manufacturer.children.isEmpty {
                                    row(manufacturer)
                                } else {
                                    DisclosureGroup(isExpanded: isExpanded(manufacturer)) {
                                        ForEach(manufacturer.children) { library in
                                            row(library)
                                                .disabled(model.hiddenLibraries.hides(manufacturer.filter))
                                        }
                                    } label: {
                                        row(manufacturer)
                                            .padding(.leading, 4)
                                    }
                                }
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .overlay {
                    if sections.isEmpty {
                        Text(filter.isActive ? "No Match" : "No libraries yet")
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            Text("Unticked libraries are left out of the panel. Their sounds stay in the file list.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
        }
        .frame(width: 330, height: 460)
        .task { tree = await model.allLibraries() }
    }

    private func sections(of tree: [Int64: [LibraryNode]]) -> [(database: SoundDatabase, manufacturers: [LibraryNode])] {
        model.databases.compactMap { database in
            guard let nodes = tree[database.id] else { return nil }
            let kept = filter.filter(nodes)
            return kept.isEmpty ? nil : (database, kept)
        }
    }

    private func row(_ node: LibraryNode) -> some View {
        Toggle(isOn: Binding {
            !model.hiddenLibraries.hides(node.filter)
        } set: { isShown in
            model.hiddenLibraries.set(node.filter, hidden: !isShown)
        }) {
            Text(node.name)
                .lineLimit(1)
                .help(node.name)
        }
        .toggleStyle(.checkbox)
    }

    /// Opened by hand, or by the filter when it's there for its libraries.
    private func isExpanded(_ manufacturer: LibraryNode) -> Binding<Bool> {
        Binding {
            expanded.contains(manufacturer.filter) || (filter.isActive && !filter.matches(manufacturer.name))
        } set: { isOpen in
            if isOpen { expanded.insert(manufacturer.filter) } else { expanded.remove(manufacturer.filter) }
        }
    }
}
