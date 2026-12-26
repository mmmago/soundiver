import SwiftUI

/// In place of the file list: the universe of the database, with its legend, the sounds like the selected one,
/// and the zoom buttons.
struct UniverseView: View {
    let model: AppModel
    @Environment(\.windowBackground) private var background

    var body: some View {
        let universe = model.universe
        GeometryReader { geometry in
            UniverseCanvas(model: model, universe: universe, emphasized: emphasized, background: background)
                .clipped()
                .overlay {
                    if universe.map == nil {
                        placeholder(universe)
                    }
                }
                .overlay(alignment: .top) {
                    UniverseStatusView(universe: universe)
                        .covering("status", universe.commands)
                        .padding(.top, 10)
                }
                .overlay(alignment: .topLeading) {
                    if universe.map != nil, geometry.size.width > 560 {
                        UniverseLegend(universe: universe, categories: model.categories)
                            .covering("legend", universe.commands)
                            .padding(.top, 46)
                            .padding(.leading, 10)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if universe.map != nil, geometry.size.width > 400 {
                        // Above the zoom buttons, which are in the same corner: scrolls when there isn't room.
                        SimilarSoundsPanel(model: model, universe: universe)
                            .covering("similar", universe.commands)
                            .frame(maxHeight: max(geometry.size.height - 46 - Self.zoomControlsReserve, 120), alignment: .top)
                            .padding(.top, 46)
                            .padding(.trailing, 10)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if universe.map != nil {
                        UniverseZoomControls(commands: universe.commands)
                            .covering("zoom", universe.commands)
                            .padding(12)
                    }
                }
        }
    }

    /// The height of `UniverseZoomControls` with its padding, and a gap.
    private static let zoomControlsReserve: CGFloat = 28 + 8 + 12 + 10

    /// Only the sounds of the list are lit, when it shows part of the database: a folder, a category, a search or a library of the panel.
    private var emphasized: Set<Int64>? {
        let narrowed: Bool = switch model.scope {
        case .folder, .localCategory, .uncategorized: true
        default: !model.searchText.trimmingCharacters(in: .whitespaces).isEmpty || !model.activeTranscriptText.isEmpty
            || model.activeLibrary != nil
        }
        return narrowed ? model.resultSet : nil
    }

    @ViewBuilder private func placeholder(_ universe: UniverseModel) -> some View {
        if universe.isLayingOut || universe.isListening {
            ContentUnavailableView {
                Label("Listening to the Sounds", systemImage: "fireworks")
            } description: {
                Text("Each sound is listened to once, then placed near those that sound like it. The universe appears as it goes.")
            }
        } else {
            ContentUnavailableView {
                Label("No Sounds to Show", systemImage: "fireworks")
            } description: {
                Text("Connect the disk of this database to listen to its sounds.")
            }
        }
    }
}
