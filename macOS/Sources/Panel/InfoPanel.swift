import SwiftUI

/// Right of the file list, opened and closed by the square at the right end of its header: the metadata of the sound shown,
/// or the libraries of the list. Its bar has the height of the list's, and takes the place of the title bar too.
struct InfoPanel: View {
    @Bindable var model: AppModel
    @State private var isChoosing = false
    /// The "Metadata" pane's, kept while "Libraries" is shown.
    @State private var metadata: MetadataPane.Shown?
    /// The "Libraries" pane's search and the manufacturers opened, kept while "Metadata" is shown.
    @State private var librariesFilter = SidebarFilter()
    @State private var expandedManufacturers: Set<LibraryFilter> = []
    @State private var hasShownLibraries = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                SidebarSegmentedControl(options: PanelPane.allCases.map { ($0, $0.title) }, selection: $model.panelPane,
                                        accentColor: model.effectiveAccentColor)
                    .frame(height: 24)
                Button {
                    isChoosing.toggle()
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: 26, height: SearchField.height)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(isChoosing ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .help(model.panelPane == .metadata ? "Choose the metadata shown, and their order" : "Choose the libraries shown")
                .accessibilityLabel(model.panelPane == .metadata ? "Metadata Shown" : "Libraries Shown")
                .popover(isPresented: $isChoosing, arrowEdge: .bottom) {
                    switch model.panelPane {
                    case .metadata: MetadataFieldsMenu(model: model)
                    case .libraries: LibrariesShownMenu(model: model)
                    }
                }
            }
            .frame(height: SearchField.height)
            .background { WindowDragHandle() }
            .padding(8)
            // Behind the controls, not around them, as in `FileListBar`.
            .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) }
            Divider()
            ZStack {
                // Once shown, the libraries stay behind the metadata, so that their list is where it was scrolled when it comes back.
                if hasShownLibraries {
                    let isShown = model.panelPane == .libraries
                    LibrariesPane(model: model, filter: $librariesFilter, expanded: $expandedManufacturers)
                        .opacity(isShown ? 1 : 0)
                        .allowsHitTesting(isShown)
                        .disabled(!isShown)
                        .accessibilityHidden(!isShown)
                }
                if model.panelPane == .metadata { MetadataPane(model: model, shown: $metadata) }
            }
            .onChange(of: model.panelPane, initial: true) { if model.panelPane == .libraries { hasShownLibraries = true } }
            // Its empty states aren't as tall as the panel: the bar stays on top.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .modifier(BarBackground())
        .ignoresSafeArea(edges: .top)
    }
}
