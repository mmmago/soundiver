import Foundation

/// Instructions shown in an alert when a DAW needs a one-time setup or permission before taking spotted sounds.
struct SpotSetup: Equatable, Sendable {
    let title: String
    let message: String
}
