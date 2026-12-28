import SwiftUI

/// How the selected sounds are heard and shown.
struct PlayerSettingsView: View {
    @Bindable var model: AppModel

    /// The outputs of the interface in use, by their names.
    private var outputs: [String] { model.routing.device?.outputs ?? [] }

    /// How a choice of output for the soloed channel is shown in its menu.
    private func soloOutputTitle(_ output: SoloOutput) -> String {
        switch output {
        case .stereoPair: "Both sides of the stereo pair"
        case .output(let index): outputs.indices.contains(index) ? outputs[index] : "Output \(index + 1) (not on this interface)"
        }
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $model.resetsClippingGain) {
                    Text("Clipping safety")
                    Text("When a newly selected sound would clip with the gain, the gain goes down to 0.5 dB under clipping.")
                }
                Toggle(isOn: $model.resetsPitch) {
                    Text("Reset the pitch with each sound")
                    Text("The pitch slider goes back to 0 st, and to the normal speed, when another sound is selected. Otherwise, it stays where it is from one sound to the next.")
                }
                Toggle(isOn: $model.skipsSilence) {
                    Text("Skip silence at the start")
                    Text("The playhead of a newly selected sound goes to where it's first heard. \(model.keys[.playFromStart].map { "\($0.title) still plays" } ?? "“Play from Start” still plays") it from its very start. Only for listening: it's spotted whole.")
                }
                Toggle(isOn: $model.autoDecodesMS) {
                    Text("Auto decode MS")
                    Text("Turns “MS” on for the stereo files with “MS” in their name, such as “Forest_MS.wav”, and off for the others.")
                }
                Toggle(isOn: $model.combinesMultiMono) {
                    Text("Put multi-mono files together")
                    Text("Mono files selected together that are the channels of one sound, named as in film (“Rain.L.wav”, “Rain.R.wav”, “Rain.C.wav”, “Rain.LFE.wav” or “Rain.Sw.wav”, “Rain.Ls.wav”, “Rain.Rs.wav”), are heard, shown and spotted as one.")
                }
            }
            Section("Solo") {
                Toggle(isOn: $model.soloesInPlace) {
                    Text("Solo in place")
                    Text("Click a channel's name on the right of the waveform to hear it alone; Shift-click to solo more than one. In place, each is heard where it is anyway: the left channel on the left. Only for listening: what is spotted keeps every channel.")
                }
                LabeledContent {
                    MenuPicker("Soloed channel comes out of", selection: $model.soloOutput, value: soloOutputTitle(model.soloOutput)) {
                        Text(soloOutputTitle(.stereoPair)).tag(SoloOutput.stereoPair)
                        Divider()
                        ForEach(outputs.indices, id: \.self) { index in
                            Text(soloOutputTitle(.output(index))).tag(SoloOutput.output(index))
                        }
                        if case .output(let index) = model.soloOutput, !outputs.indices.contains(index) {
                            Text(soloOutputTitle(model.soloOutput)).tag(model.soloOutput)
                        }
                    }
                } label: {
                    Text("Soloed channel comes out of")
                    Text(model.routing.device.map { "On “\($0.name)”." } ?? "No output in use.")
                }
                .disabled(model.soloesInPlace)
            }
        }
        .formStyle(.grouped)
    }
}
