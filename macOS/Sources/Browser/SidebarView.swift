import SwiftUI

struct SidebarView: View {
    @Bindable var model: AppModel
    @State private var filter = SidebarFilter()

    /// How much higher the list starts than macOS puts it.
    private static let rise = 13.0

    var body: some View {
        List(selection: $model.scope) {
            Label {
                Text("Local sounds")
            } icon: {
                SidebarIcon(systemName: "waveform")
            }
            .tag(LibraryScope.all)
            .modifier(SidebarRowStyle(isActiveSource: model.scope != .all))

            localBrowser
        }
        .listStyle(.sidebar)
        // "Local sounds" is level with the search field, under the buttons of the window.
        .padding(.top, -Self.rise)
        .overlay {
            if showsNoDatabases {
                noDatabases
            }
        }
        .modifier(SidebarBackground())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if let filterPrompt {
                    SidebarFilterField(prompt: filterPrompt, text: $filter.text)
                        .padding(.horizontal)
                        .padding(.top, 10)
                }
                switch model.localBrowseMode {
                case .files:
                    Button("Add Database…", systemImage: "plus", action: model.chooseFolder)
                        .labelStyle(.titleAndIcon)
                        // macOS's borderless buttons are gray: it looked disabled.
                        .buttonStyle(BarButtonStyle())
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                case .categories:
                    CategoriesBar(model: model)
                }
            }
            // The list scrolls behind.
            .modifier(BarBackground())
            .overlay(alignment: .top) { Divider() }
        }
        .overlay { FolderDropArea(take: model.addDatabases) }
        // Each list has its own names: the text of another one would hide them.
        .onChange(of: filterPrompt) { filter.text = "" }
    }

    /// What the field at the bottom searches, or nil when the list has nothing to search.
    private var filterPrompt: String? {
        switch model.localBrowseMode {
        case .files: nil
        case .categories: "Search Categories"
        }
    }

    private var showsNoDatabases: Bool {
        model.localBrowseMode == .files && model.databases.isEmpty
    }

    /// Like "Can't show this sound" in the waveform: centered, pointing at the "Add Database…" button at the bottom.
    private var noDatabases: some View {
        VStack(spacing: 6) {
            Image(systemName: "externaldrive.badge.questionmark")
                .font(.title)
                .foregroundStyle(.tertiary)
                .padding(.bottom, 2)
            Text("No local databases yet")
                .font(.headline)
            Text("Add one below, or drop a folder here.")
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }

    private var noMatch: some View {
        Text("No Match")
            .foregroundStyle(.secondary)
            .padding(.vertical, 4)
    }

    @ViewBuilder
    private var localBrowser: some View {
        SidebarSegmentedControl(
            options: LocalBrowseMode.allCases.map { ($0, $0.title) },
            selection: $model.localBrowseMode,
            accentColor: model.effectiveAccentColor
        )
        .frame(height: 24)
        .padding(.top, 10)
        .padding(.bottom, 0)
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
        .listRowSeparator(.hidden)

        switch model.localBrowseMode {
        case .files:
            // Without any, `noDatabases` is shown in the middle of the sidebar instead.
            if !model.databases.isEmpty {
                Section("Databases") {
                    ForEach(model.databases) { DatabaseRow(model: model, database: $0) }
                }
            }
        case .categories:
            Section {
                if model.categories.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No categories yet.")
                            .foregroundStyle(.secondary)
                        Text("Right-click any sound to set its category, or let Soundiver sort them from their descriptions.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 4)
                } else {
                    let database = model.scope?.categoryDatabase
                    let categories = model.sidebarCategories.filter { filter.matches($0.name) }
                    ForEach(categories) { CategoryRow(model: model, category: $0, database: database) }
                    // Stays while it is selected, even when its last sound gets a category.
                    let isUncategorizedSelected = model.scope == .uncategorized(database: database)
                    let showsUncategorized = (model.uncategorizedCount > 0 || isUncategorizedSelected)
                        && (filter.matches("Uncategorized") || isUncategorizedSelected)
                    if showsUncategorized {
                        UncategorizedRow(count: model.uncategorizedCount, database: database)
                    }
                    if categories.isEmpty && !showsUncategorized {
                        noMatch
                    }
                }
            } header: {
                categorySectionHeader(in: categoryDatabaseName, showReset: isLocalCategoryFiltered) {
                    model.scope = model.scope?.categoryDatabase.map(LibraryScope.database) ?? .all
                }
            }
        }
    }

    private var isLocalCategoryFiltered: Bool {
        model.scope?.dependsOnCategories == true
    }

    /// The name of the database chosen in "Files", whose categories are shown. "Local sounds" shows those of every database.
    private var categoryDatabaseName: String? {
        model.scope?.categoryDatabase.flatMap { id in model.databases.first { $0.id == id }?.name }
    }

    private func categorySectionHeader(in databaseName: String?, showReset: Bool, reset: @escaping () -> Void) -> some View {
        HStack {
            Text(databaseName.map { "Categories in \($0)" } ?? "Categories")
                .lineLimit(1)
                .truncationMode(.middle)
                .help(databaseName.map { "Only the sounds of “\($0)”. Click Local sounds to see every database." } ?? "")
            if showReset {
                Spacer()
                Button("Reset", action: reset)
                    .buttonStyle(.borderless)
                    .font(.caption)
            }
        }
        .padding(.trailing, 8)
    }
}
