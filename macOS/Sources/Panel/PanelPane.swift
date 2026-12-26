import Foundation

/// What the panel right of the file list shows.
enum PanelPane: String, CaseIterable, Identifiable {
    case metadata, libraries

    var id: Self { self }

    var title: String {
        switch self {
        case .metadata: "Metadata"
        case .libraries: "Libraries"
        }
    }
}
