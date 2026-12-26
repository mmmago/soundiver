import SwiftUI

struct RoutingSettingsView: View {
    let routing: OutputRouting
    @State private var format: ChannelFormat?
    @State private var level = RoutingLevel.full
    @AppStorage("routingCustomLevel") private var customLevel = -9.0

    init(routing: OutputRouting, format: ChannelFormat) {
        self.routing = routing
        _format = State(initialValue: format)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            List(selection: $format) {
                ForEach(ChannelFormat.sections.indices, id: \.self) { section in
                    Section {
                        ForEach(ChannelFormat.sections[section]) { format in
                            Text(format.title)
                                .foregroundStyle(routing.device.map { format.channelCount > $0.outputs.count } == true ? .secondary : .primary)
                                .help(routing.device.map { format.channelCount > $0.outputs.count } == true
                                      ? "More channels than the interface has outputs: they can be mixed to fewer." : "")
                        }
                    }
                }
            }
            .listStyle(.bordered)
            .frame(width: 140)

            if let device = routing.device, let format {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        OutputDevicePicker(routing: routing)
                        Text("^[\(device.outputs.count) output](inflect: true)").foregroundStyle(.secondary)
                    }
                    if routing.chosenUID != nil, !routing.usesChosenDevice {
                        Text("Not connected: “\(device.name)”, the macOS output, is used until it's back.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    RoutingGrid(format: format, outputs: device.outputs, matrix: routing.matrix(for: format), toggle: toggle)
                        .frame(maxHeight: .infinity, alignment: .top)
                    HStack {
                        Button("Mix to Stereo", action: foldDown)
                            .disabled(routing.isFoldedDown(format))
                            .help("Everything on the main pair of outputs, without the LFE")
                        Button("Match Speakers", action: matchSpeakers)
                            .disabled(routing.matchedSpeakers(format).map { $0 == routing.matrix(for: format) } ?? true)
                            .help(routing.matchedSpeakers(format) == nil
                                  ? "Set up the interface's speakers in Audio MIDI Setup (Configure Speakers) to send each channel to its speaker"
                                  : "Each channel on the output of its speaker, as set up in Audio MIDI Setup")
                        Button("One Output per Channel", action: spread)
                            .disabled(device.outputs.count < format.channelCount)
                            .help("In the order of the channels in the file (SMPTE): left on the first output, right on the second, center on the third, and so on")
                    }
                    Text("Only for listening: what is sent to Pro Tools doesn't change.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                RoutingLevelPicker(level: $level, customLevel: $customLevel)
            } else {
                ContentUnavailableView("No audio output", systemImage: "speaker.slash", description: Text("Connect an audio interface or choose one in the macOS sound settings."))
            }
        }
        .padding(20)
        .onAppear(perform: routing.refresh)
    }

    /// Clicking a route again with the same level removes it.
    private func toggle(_ channel: Int, _ output: Int) {
        guard let format else { return }
        let decibels = level.decibels ?? customLevel
        var matrix = routing.matrix(for: format)
        matrix[channel, output] = matrix[channel, output] == decibels ? nil : decibels
        routing.set(matrix, for: format)
    }

    private func foldDown() {
        if let format { routing.foldDown(format) }
    }

    private func matchSpeakers() {
        if let format, let matrix = routing.matchedSpeakers(format) { routing.set(matrix, for: format) }
    }

    private func spread() {
        if let format { routing.set(RoutingMatrix(oneOutputEach: format), for: format) }
    }
}
