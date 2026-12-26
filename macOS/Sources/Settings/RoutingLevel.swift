import SwiftUI

/// The level given to a route when it's clicked.
enum RoutingLevel: Int, CaseIterable, Identifiable {
    case full, minus3, minus6, custom

    static let customRange = -60.0...0

    var id: Self { self }

    /// nil for the custom one.
    var decibels: Double? {
        switch self {
        case .full: 0
        case .minus3: -3
        case .minus6: -6
        case .custom: nil
        }
    }

    /// Dark enough for white text.
    var color: Color {
        let color: Color = switch self {
        case .full: .green
        case .minus3: .orange
        case .minus6: .red
        case .custom: .gray
        }
        // As dark as the others, orange is brown.
        return color.mix(with: .black, by: self == .minus3 ? 0.12 : 0.3)
    }

    static func color(for decibels: Double) -> Color {
        (allCases.first { $0.decibels == decibels } ?? .custom).color
    }

    static func text(_ decibels: Double) -> String { decibels.formatted(.number.precision(.fractionLength(0...1))) }
}
