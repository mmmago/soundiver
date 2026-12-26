/// Records one step to undo per gesture on a control (`AppModel`): from the press to the release, however many values it went through.
/// Gestures can be nested: the step is the outer one's.
@MainActor protocol EditRecorder: AnyObject, Sendable {
    func beginEdit()
    func endEdit()
}

extension EditRecorder {
    /// `change` as one step.
    func edit(_ change: () -> Void) {
        beginEdit()
        change()
        endEdit()
    }
}
