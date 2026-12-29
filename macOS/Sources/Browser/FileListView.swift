import SwiftUI

struct FileListView: View {
    let model: AppModel

    /// What its bar needs.
    static let minWidth = 540.0

    var body: some View {
        let showsUniverse = model.universe.isShown
        VStack(spacing: 0) {
            FileListBar(model: model)
            if model.tabs.count > 1 {
                BrowserTabBar(model: model)
            }
            // Stays behind the universe: the selection, the keys and the scroll position stay as they are.
            FileTable(model: model, version: model.resultsVersion, columns: model.fileColumns.shown, accentColor: model.effectiveAccentColor, waveColor: model.effectiveWaveformColor,
                      rowScale: model.fileRowScale, isPanelShown: model.isPanelShown)
                .overlay {
                    if model.results.isEmpty, !model.searchText.isEmpty || !model.activeTranscriptText.isEmpty {
                        ContentUnavailableView.search(text: model.searchText.isEmpty ? model.activeTranscriptText : model.searchText)
                    }
                }
                .opacity(showsUniverse ? 0 : 1)
                .allowsHitTesting(!showsUniverse)
                .accessibilityHidden(showsUniverse)
                .overlay {
                    if showsUniverse {
                        UniverseView(model: model)
                    }
                }
        }
        // The bar takes the place of the title bar.
        .ignoresSafeArea(edges: .top)
    }
}
