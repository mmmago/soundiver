import SwiftUI

/// How the sampler gets its sounds.
struct SamplerSettingsView: View {
    @Bindable var sampler: SamplerModel

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $sampler.sendsWhenOpened) {
                    Text("Send the selection when opening the sampler")
                    Text("The “Sampler” button also sends the selected sound, or its selected portions, to the next free track. What was just sent isn't sent again while it's still there.")
                }
                Picker(selection: $sampler.sendsRegions) {
                    Text("Regions of one track").tag(true)
                    Text("One track each").tag(false)
                } label: {
                    Text("Several portions of a sound become")
                    Text("As regions, the whole sound goes on one track, and each note plays one of them, by chance (“REGION”).")
                }
            }
        }
        .formStyle(.grouped)
    }
}
