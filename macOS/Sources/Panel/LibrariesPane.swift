import SwiftUI

/// The panel's "Libraries": the manufacturers of the sidebar's database, of every one under "Local sounds" (their first folders), each opening on its libraries (the folders under
/// it), counted with the sidebar's category and the searches. Choosing one narrows the list to it while the panel is shown, the sidebar
/// going to its database when it showed another one; "All Libraries" goes back.
struct LibrariesPane: View {
    let model: AppModel
    /// Kept by the panel, like the manufacturers opened by hand, while "Metadata" is shown.
    @Binding var filter: SidebarFilter
    @Binding var expanded: Set<LibraryFilter>

    var body: some View {
        let sections = shownSections
        return List(selection: selection) {
            Label {
                Text("All Libraries")
            } icon: {
                SidebarIcon(systemName: "books.vertical")
            }
            .tag(LibraryFilter.all)
            .modifier(SidebarRowStyle())
            if let chosen = model.library, !isListed(chosen, in: sections) {
                // Nothing of it is found now: it stays, to be left.
                LibraryRow(node: LibraryNode(filter: chosen, count: 0))
            }
            ForEach(sections, id: \.database.id) { section in
                Section(section.database.name) {
                    ForEach(section.manufacturers) { manufacturer in
                        if manufacturer.children.isEmpty {
                            LibraryRow(node: manufacturer)
                        } else {
                            DisclosureGroup(isExpanded: isExpanded(manufacturer)) {
                                ForEach(manufacturer.children) { LibraryRow(node: $0) }
                            } label: {
                                LibraryRow(node: manufacturer)
                                    .padding(.leading, 4)
                            }
                        }
                    }
                }
            }
            if sections.isEmpty && filter.isActive && !model.libraryTree.isEmpty {
                Text("No Match")
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            }
        }
        .listStyle(.sidebar)
        .modifier(SidebarBackground())
        .overlay {
            if model.isLoadingLibraries {
                ProgressView()
                    .controlSize(.small)
            } else if model.libraryTree.isEmpty && model.library == nil {
                noLibraries
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                if let hidden = hiddenLibraryShown {
                    // The sound shown is in a library unticked in "…".
                    Text("Hidden library")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .help("“\(hidden.name)” is hidden in “…”")
                }
                SidebarFilterField(prompt: "Search Libraries", text: $filter.text)
            }
            .padding(10)
            .modifier(BarBackground())
            .overlay(alignment: .top) { Divider() }
        }
        // The manufacturer of the library chosen elsewhere (another tab) is opened.
        .onChange(of: model.library, initial: true) { revealChosen() }
    }

    /// The databases in the sidebar's order, without the hidden libraries, with the manufacturers the filter keeps: those whose name
    /// matches, with all their libraries, and those with a library that matches, with only these.
    private var shownSections: [(database: SoundDatabase, manufacturers: [LibraryNode])] {
        model.databases.compactMap { database in
            guard let nodes = model.libraryTree[database.id] else { return nil }
            let kept = filter.filter(model.hiddenLibraries.shown(nodes))
            return kept.isEmpty ? nil : (database, kept)
        }
    }

    /// The library of the sound shown, when it's hidden.
    private var hiddenLibraryShown: LibraryFilter? {
        guard let file = model.file, let database = model.databases.first(where: { $0.id == file.databaseID }),
              let library = LibraryFilter.containing(file, in: database), model.hiddenLibraries.hides(library) else { return nil }
        return library
    }

    private func isListed(_ chosen: LibraryFilter, in sections: [(database: SoundDatabase, manufacturers: [LibraryNode])]) -> Bool {
        sections.contains { $0.manufacturers.contains { $0.filter == chosen || $0.children.contains { $0.filter == chosen } } }
    }

    /// Opened by hand, or by the filter when it's there for its libraries.
    private func isExpanded(_ manufacturer: LibraryNode) -> Binding<Bool> {
        Binding {
            expanded.contains(manufacturer.filter) || (filter.isActive && !filter.matches(manufacturer.name))
        } set: { isOpen in
            if isOpen { expanded.insert(manufacturer.filter) } else { expanded.remove(manufacturer.filter) }
        }
    }

    private func revealChosen() {
        guard let chosen = model.library, let slash = chosen.path.firstIndex(of: "/") else { return }
        expanded.insert(LibraryFilter(database: chosen.database, path: String(chosen.path[..<slash])))
    }

    private var selection: Binding<LibraryFilter?> {
        Binding { model.library ?? .all } set: { model.chooseLibrary($0 == .all ? nil : $0) }
    }

    private var noLibraries: some View {
        VStack(spacing: 6) {
            Text(model.searchText.isEmpty && model.activeTranscriptText.isEmpty ? "No libraries yet" : "No library among the sounds found")
                .font(.headline)
            Text("The first folders of each database are its manufacturers, and the folders in them their libraries.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }
}
