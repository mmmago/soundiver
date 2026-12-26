import SwiftUI

struct HostView: View {
    @Bindable var model: HostModel
    let levels: HostLevels
    /// The loudest sample that each channel of the track got since the last time.
    let peaks: () -> [Float]
    let update: () -> Void
    private let accent = RGBColor.load(forKey: "accentColor", from: .soundiver) ?? .defaultAccent

    private static let logo = Bundle.soundiver.url(forResource: "icon", withExtension: "svg").flatMap(NSImage.init(contentsOf:))

    static let size = CGSize(width: 380, height: 320)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 8) {
                if let logo = Self.logo {
                    // Its top is as dark as the window: the line shows where it ends.
                    Image(nsImage: logo).resizable().frame(width: 20, height: 20)
                        .overlay { RoundedRectangle(cornerRadius: 4.14, style: .circular).strokeBorder(.white.opacity(0.22), lineWidth: 0.5) }
                        .accessibilityHidden(true)
                }
                Text("Soundiver Host").font(.headline).frame(height: 20)
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    HStack(spacing: 6) {
                        Circle().fill(light).frame(width: 8, height: 8)
                        Text(model.status.title).font(.callout).foregroundStyle(.secondary)
                    }
                    .frame(height: 20)
                    // Always there, so that nothing moves when it comes.
                    Text("\(Int(model.latency)) ms latency").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        .help("How long after the app the sound is heard here")
                        .opacity(model.status == .receiving ? 1 : 0)
                        .accessibilityHidden(model.status != .receiving)
                }
            }
            Picker("Source", selection: $model.strip) {
                Text("Master").tag(SamplerRenderer.master)
                Divider()
                ForEach(0..<SamplerRenderer.trackCount, id: \.self) { Text(model.title(of: $0)).tag($0) }
            }
            .help("What comes from the sampler of the app: its master, or one of its tracks, after its effects, fader and pan")
            HostMeter(speakers: model.speakers, isReceiving: model.status == .receiving, levels: peaks)
                // As wide as its bars, with the scale.
                .frame(maxWidth: CGFloat(model.speakers.count) * 26 + 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                if let note { Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                Spacer(minLength: 0)
                if model.status == .appClosed || model.status == .ready { Button("Open Soundiver", action: model.openApp) }
            }
            .frame(height: 28)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: RGBColor.defaultBackground))
        .tint(accent.color)
        .task {
            while !Task.isCancelled {
                update()
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    private var light: AnyShapeStyle {
        switch model.status {
        case .receiving: AnyShapeStyle(.green)
        case .ready: AnyShapeStyle(.secondary)
        case .notRunning, .appClosed: AnyShapeStyle(.orange)
        }
    }

    /// What to do about it, or what isn't heard.
    private var note: String? {
        switch model.status {
        case .notRunning: return "Your DAW isn't running this track: press Play in it. In Logic Pro, use Host on a software instrument track."
        case .appClosed: return "Open Soundiver, then play its sampler."
        case .ready: return nil
        case .receiving:
            let leftOut = model.leftOut(levels)
            return leftOut.isEmpty ? nil : "Not on this track: \(list(leftOut))"
        }
    }

    private func list(_ speakers: [Speaker]) -> String { speakers.sorted { Speaker.filmOrder.firstIndex(of: $0)! < Speaker.filmOrder.firstIndex(of: $1)! }.map(\.shortTitle).joined(separator: " ") }
}
