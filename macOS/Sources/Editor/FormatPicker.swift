import SwiftUI

/// What the sound is converted to before it's sent to Pro Tools. It's heard and shown converted too.
struct FormatPicker: View {
    @Binding var format: ChannelFormat?

    /// The formats of each section, with a divider between them. nil is the original.
    private func picker(_ title: String, _ sections: [[ChannelFormat?]]) -> some View {
        Picker(title, selection: $format) {
            ForEach(sections.indices, id: \.self) { section in
                if section > 0 { Divider() }
                ForEach(sections[section], id: \.self) { format in
                    Text(format?.title ?? "Original").tag(format)
                }
            }
        }
        .pickerStyle(.inline)
        .labelsHidden()
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "hifispeaker.2")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Menu {
                // Mono to 9.1 here, the formats with heights and Ambisonics in submenus: the menu stays shorter than the screen.
                picker("Convert to", [[nil]] + Array(ChannelFormat.sections[0...1]).map { $0.map(Optional.init) })
                Divider()
                Menu("Immersive") { picker("Immersive", Array(ChannelFormat.sections[2...3]).map { $0.map(Optional.init) }) }
                Menu("Ambisonics") { picker("Ambisonics", [ChannelFormat.sections[4].map(Optional.init)]) }
            } label: {
                MenuPickerLabel(format?.title ?? "Original")
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel("Convert to")
            .accessibilityValue(format?.title ?? "Original")
        }
        .help("Convert to another format. Missing channels stay silent, extra ones are mixed down: center, surrounds and heights at −3 dB, without the LFE. Ambisonics are encoded from the direction of each speaker, or decoded to them. The sound file isn't changed.")
    }
}
