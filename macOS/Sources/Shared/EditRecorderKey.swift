import SwiftUI

extension EnvironmentValues {
    /// What the controls of the sound tell when they're pressed and released, for ⌘Z.
    @Entry var editRecorder: (any EditRecorder)? = nil
}
