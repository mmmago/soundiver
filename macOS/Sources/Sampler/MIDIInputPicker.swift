import SwiftUI

/// Under the small piano and as wide: which MIDI devices play the sampler: all of those connected, none, or one.
struct MIDIInputPicker: View {
    @Bindable var midi: MIDIInput

    var body: some View {
        Menu {
            Picker("MIDI Input", selection: $midi.choice) {
                Text("All Devices").tag(MIDIChoice.all)
                Text("None").tag(MIDIChoice.none)
                Divider()
                ForEach(midi.sources) { Text($0.name).tag(MIDIChoice.source($0)) }
                if let missing { Text("\(missing.name) (not connected)").tag(MIDIChoice.source(missing)) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            SamplerPill(isWide: true) {
                HStack(spacing: 4) {
                    Text("MIDI").foregroundStyle(.secondary)
                    Text(midi.error ?? value)
                        .foregroundStyle(midi.error == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.red))
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold))
                }
                .font(.caption)
            }
        }
        .buttonStyle(.plain)
        .help(midi.error ?? (midi.sources.isEmpty ? "No MIDI device is connected" : "Connected: \(midi.sources.map(\.name).formatted())"))
        .accessibilityLabel("MIDI Input")
        .accessibilityValue(value)
    }

    private var missing: MIDISource? {
        if case .source(let source) = midi.choice, !midi.sources.contains(source) { source } else { nil }
    }

    private var value: String {
        switch midi.choice {
        case .all: midi.sources.isEmpty ? "No Device Connected" : midi.sources.count == 1 ? midi.sources[0].name : "All Devices (\(midi.sources.count))"
        case .none: "None"
        case .source(let source): missing == nil ? source.name : "\(source.name) (not connected)"
        }
    }
}
