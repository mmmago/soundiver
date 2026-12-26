import SwiftUI

/// The bar at the top of the sampler, in place of the title bar of its window: "Layout" and "Presets", then the last minute that was played.
struct SamplerTopBar: View {
    let model: AppModel
    let title: String
    /// Before the title: the buttons of the window.
    var margin: CGFloat = 12
    /// After the last minute.
    var end: CGFloat = 10
    /// "Import", in the plug-in. nil: the main window sends the sounds.
    var chooseSounds: (() -> Void)?

    /// That of a title bar: the buttons of the window are in its middle.
    static let height: CGFloat = 32

    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.callout).foregroundStyle(.secondary).lineLimit(1).allowsHitTesting(false)
            Spacer(minLength: 0)
            SamplerLayoutButtons(model: model)
            if let chooseSounds {
                Button(action: chooseSounds) {
                    SamplerPill {
                        HStack(spacing: 4) {
                            Image(systemName: "square.and.arrow.down").font(.system(size: 10))
                            Text("Import")
                        }
                    }
                }
                .buttonStyle(.plain)
                .help("Put a sound on the selected track: the item selected in REAPER, or a file. Sounds can also be dropped on the waveform")
            }
            SamplerRecorderButton(sampler: model.sampler).padding(.leading, 6)
        }
        .padding(.leading, margin)
        .padding(.trailing, end)
        .frame(height: Self.height)
    }
}
