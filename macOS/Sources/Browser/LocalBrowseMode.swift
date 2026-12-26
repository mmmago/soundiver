import Foundation

/// Two-choice view mode shown in the sidebar when browsing Local Sounds.
enum LocalBrowseMode: String, CaseIterable, Identifiable {
    case files, categories

    var id: Self { self }

    var title: String {
        switch self {
        case .files: "Files"
        case .categories: "Categories"
        }
    }
}
