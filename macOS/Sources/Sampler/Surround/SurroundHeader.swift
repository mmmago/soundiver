import SwiftUI

/// The speakers of the sampler's output, and how they're heard.
struct SurroundHeader: View {
    let sampler: SamplerModel

    var body: some View {
        let format = sampler.surround.state.format, chosen = sampler.surround.state.chosenFormat
        HStack(spacing: 8) {
            Text("SURROUND").font(.system(size: 11, weight: .bold)).foregroundStyle(Color(nsColor: SurroundColors.panel))
            Menu {
                Picker("Speakers", selection: Binding { chosen } set: { new in sampler.editRoom { $0.chosenFormat = new } }) {
                    Text("Automatic (\(sampler.surround.state.neededFormat.title))").tag(ChannelFormat?.none)
                    Divider()
                    ForEach(SurroundLayout.formats) { Text($0.title).tag(ChannelFormat?.some($0)) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                SamplerPill {
                    HStack(spacing: 4) {
                        Text("Speakers").foregroundStyle(.secondary)
                        Text(chosen == nil ? "Auto (\(format.title))" : format.title).frame(minWidth: 40, alignment: .trailing)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold))
                    }
                }
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("The speakers of the sampler's output: the master has as many channels. Automatic: those that the sounds of the tracks need, stereo at first. The outputs they go to are in Settings, “Routing”.")
            .accessibilityLabel("Speakers")
            .accessibilityValue(chosen == nil ? "Automatic, \(format.title)" : format.title)
            Text(hint).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            Button(action: sampler.toggleSurround) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary).frame(width: 20, height: 20).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Close. Everything stays as it is set.")
            .accessibilityLabel("Close")
        }
    }

    private var hint: String {
        if sampler.surround.isDrawing { return "Draw the line in the room" }
        if sampler.shownSources.isEmpty { return "Send sounds to the tracks: each one is a source" }
        if sampler.player.isFolded { return "This output doesn't have them all: heard in stereo" }
        return sampler.surround.state.format == .stereo ? "In stereo, only left and right are heard" : ""
    }
}
