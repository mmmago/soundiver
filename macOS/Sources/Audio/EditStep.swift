/// One step to undo: a drag of a fader, the pitch slider or the pan knob, a click of the pitch's arrows, a reset, a line edited.
struct EditStep: Equatable, Sendable {
    let before: SoundEdits
    let after: SoundEdits
}
