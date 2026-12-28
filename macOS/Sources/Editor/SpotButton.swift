import SwiftUI

/// "Spot to", its key, and where to: Pro Tools, Ableton Live, Logic Pro, REAPER, Cubase, SoundCraft, DaVinci Resolve or Premiere Pro.
struct SpotButton: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(spacing: 6) {
            if case .sending(_, let count) = model.spotStatus, count > 1 {
                Button("Stop Sending", systemImage: "stop.fill", action: model.stopSpotting)
                    .buttonStyle(BarButtonStyle())
            } else {
                Button(action: model.spot) {
                    HStack(spacing: 6) {
                        Text("Spot to")
                        if let shortcut = model.keys[.spot] {
                            Text(shortcut.title)
                                .font(.caption)
                                .bold()
                                .padding(.horizontal, 5)
                                .background(.tertiary, in: .rect(cornerRadius: 3))
                                .accessibilityHidden(true)
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.selectedIDs.isEmpty || model.isSpotting)
                .help("Send the selected sounds, or the selected portion, to \(model.spotTarget.title), \(model.spotTarget.placement)")
            }
            MenuPicker("Spot to", selection: $model.spotTarget, value: model.spotTarget.title) {
                ForEach(SpotTarget.allCases) { target in
                    Text(target.title)
                }
            }
            .disabled(model.isSpotting)
            .help("Where the sounds are spotted")
        }
        .fixedSize()
    }
}
