import SwiftUI

/// The waveform of the selected track, or why there is none.
struct SamplerWaveformPanel: View {
    let model: AppModel

    var body: some View {
        let track = model.sampler.track
        SamplerWaveform(model: model, sample: track.sample, region: track.region, portions: track.playsPortions ? track.portions : nil, lines: track.lines, gain: track.gain, isSounding: model.sampler.player.isSounding,
                        track: track.id, waveColor: model.effectiveWaveformColor, highlightColor: model.effectiveWaveformHighlightColor)
            .clipShape(.rect(cornerRadius: 6))
            .overlay {
                Group {
                    switch track.content {
                    case .empty where track.isMaster: Text("Master: its effects, its fader and its pan are for every track").foregroundStyle(.secondary)
                    case .empty where model.sampler.isPlugin: Text("Drop a sound here, or use “Import”").foregroundStyle(.secondary)
                    case .empty:
                        Text(model.keys.hint("Send a sound here from the main window, with the arrow beside “Sampler”", .sendToSampler)).foregroundStyle(.secondary)
                    case .loading: ProgressView("Loading…").controlSize(.small)
                    case .failed(let error):
                        VStack(spacing: 4) {
                            Text("Can't load “\(track.name)”").font(.headline)
                            Text(error).foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.center)
                        .padding()
                    case .ready where track.playsPortions && track.portions.isEmpty:
                        Text("Drag here to select the regions that the keys play")
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color(nsColor: SamplerWaveformNSView.background).opacity(0.85), in: .rect(cornerRadius: 5))
                    case .ready: EmptyView()
                    }
                }
                .allowsHitTesting(false)
            }
    }
}

/// SwiftUI's side of `SamplerWaveformNSView`.
private struct SamplerWaveform: NSViewRepresentable {
    let model: AppModel
    let sample: SampleData?
    let region: SampleRegion
    let portions: Portions?
    let lines: SamplerLines
    let gain: Double
    let isSounding: Bool
    let track: Int
    let waveColor: RGBColor
    let highlightColor: RGBColor

    func makeNSView(context: Context) -> SamplerWaveformNSView { SamplerWaveformNSView(model: model) }

    func updateNSView(_ view: SamplerWaveformNSView, context: Context) {
        view.update(sample: sample, region: region, portions: portions, lines: lines, gain: gain, output: model.sampler.player.renderer.outputs[track], isSounding: isSounding,
                    waveColor: waveColor.nsColor, highlightColor: highlightColor.nsColor)
    }
}
