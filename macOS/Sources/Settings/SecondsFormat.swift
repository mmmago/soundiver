import Foundation

/// A number of seconds in a text field: shown as the user's region writes it, and read with a point or a comma.
struct SecondsFormat: ParseableFormatStyle {
    var locale = Locale.autoupdatingCurrent

    func format(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...3)).grouping(.never).locale(locale))
    }

    var parseStrategy: Strategy { Strategy() }

    struct Strategy: ParseStrategy {
        func parse(_ value: String) throws -> Double {
            guard let seconds = Double(value.trimmingCharacters(in: .whitespaces).replacing(",", with: ".")), seconds.isFinite else {
                throw CocoaError(.formatting)
            }
            return seconds
        }
    }
}
