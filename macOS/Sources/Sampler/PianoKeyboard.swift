import SwiftUI

/// SwiftUI's side of `PianoNSView`.
struct PianoKeyboard: NSViewRepresentable {
    let sampler: SamplerModel
    let pressed: Set<Int>
    /// The C it starts from, and the computer's keys too.
    let first: Int
    let color: NSColor

    func makeNSView(context: Context) -> PianoNSView { PianoNSView(sampler: sampler) }

    func updateNSView(_ view: PianoNSView, context: Context) { view.update(pressed: pressed, first: first, color: color) }
}
