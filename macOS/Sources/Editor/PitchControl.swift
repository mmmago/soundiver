import SwiftUI

struct PitchControl: View {
    @Bindable var model: AppModel
    /// A shorter slider and less room, for a narrow window.
    let isCompact: Bool
    /// What the slider shows apart from the pitch, while it's dragged or its key held over it: the speed (⌘) or the fine pitch (⌃).
    @State private var shown: ResettableNSSlider.Hand?

    var body: some View {
        HStack(spacing: 6) {
            PitchPresetMenu(model: model)
            PitchSlider(semitones: $model.settings.semitones, speed: $model.settings.speedChange, shown: $shown)
                .frame(minWidth: isCompact ? 60 : 130, idealWidth: isCompact ? 60 : 130, maxWidth: 280)
                .help("Pitch, in semitones. ⌃-drag: finer, in hundredths of a semitone. ⌘-drag: the speed, without changing the pitch"
                      + (model.usesPitchProgram ? ", by the custom engine when it can" : "")
                      + ". ⌥-click to reset (⌘⌥-click: the speed). Hold ⌘ or ⌃ over it to see the speed or the fine pitch.")
            // As wide as the longest value, so that the arrows don't move under the mouse.
            ZStack {
                Text(Self.text(PitchSlider.range.upperBound - PitchSlider.fineStep)).hidden()
                Text(SpeedChange(SpeedChange.fastest).text).hidden()
            }
            .overlay(alignment: .trailing) {
                Group {
                    if shown == .second {
                        Text(model.settings.speedChange.text)
                    } else {
                        Text(Self.text(model.settings.semitones, fine: shown == .fine))
                    }
                }
                .fixedSize()
            }
            .monospacedDigit()
            .fixedSize()
            .padding(.leading, -6)
            .help(shown == .second ? "Speed change, without changing the pitch" : "")
            // Each click, one step to undo.
            Stepper("Pitch", value: Binding { model.settings.semitones } set: { value in model.edit { model.settings.semitones = value } },
                    in: PitchSlider.range, step: 1)
                .labelsHidden()
                // At rest ("0 st"), the value and its arrows are in the middle of what is between the slider and the tick box.
                .padding(.trailing, isCompact ? 8 : 20)
            Toggle("Keep length", isOn: $model.settings.keepsLength)
                .fixedSize()
                .help("On: the pitch changes and the length stays. Off: the sound plays faster or slower, like tape. The speed change (⌘ on the slider) keeps the pitch either way.")
        }
    }

    /// "+3 st", or with hundredths when it has some, or always while it's tuned finely: "+3.25 st", "+3.00 st".
    static func text(_ semitones: Double, fine: Bool = false) -> String {
        let decimals = fine || (semitones * 100).rounded() != (semitones.rounded() * 100) ? 2 : 0
        return semitones.formatted(.number.sign(strategy: .always(includingZero: false)).precision(.fractionLength(decimals))) + " st"
    }
}
