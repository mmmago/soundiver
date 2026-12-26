import Foundation

/// How the level meter at the bottom right is drawn (Appearance settings).
enum MeterStyle: String, CaseIterable, Identifiable {
    /// Plain bars over their zones, falling slowly.
    case classic
    /// Columns of lamps that glow and fade like bulbs (`MeterLamps`), dark at once when the sound stops.
    case analog

    var id: Self { self }

    var title: String {
        switch self {
        case .classic: "Classic"
        case .analog: "Analog"
        }
    }
}
