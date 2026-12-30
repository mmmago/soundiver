import SwiftUI

/// SwiftUI's side of `WaveformNSView`.
struct WaveformEditor: NSViewRepresentable {
    let model: AppModel
    let audioURL: URL?
    let waveform: WaveformData?
    let portions: Portions
    let cursor: Int
    let gain: Float
    let clipGain: ClipGain
    let image: StereoImage
    let pitchLine: PitchLine
    let isPlaying: Bool
    /// nil is the accent color of macOS.
    let waveColor: RGBColor?
    let highlightColor: RGBColor?
    let channelNames: [Int: String]
    let solo: Set<Int>
    let showsMonoBadge: Bool
    let transcript: Transcript?
    let passages: [Int: Portions]
    let heightZoom: WaveformZoom
    let showsLines: Bool
    let showsSpectrogram: Bool
    let spectrogramTint: RGBColor
    let spectrogramOpacity: Double

    func makeNSView(context: Context) -> WaveformNSView { WaveformNSView(model: model) }

    func updateNSView(_ view: WaveformNSView, context: Context) {
        view.update(url: audioURL, waveform: waveform, portions: portions, cursor: cursor, gain: gain, clipGain: clipGain, image: image, pitchLine: pitchLine, isPlaying: isPlaying,
                    waveColor: waveColor, highlightColor: highlightColor, channelNames: channelNames, solo: solo, showsMonoBadge: showsMonoBadge, transcript: transcript, passages: passages,
                    heightZoom: heightZoom, showsLines: showsLines,
                    showsSpectrogram: showsSpectrogram, spectrogramTint: spectrogramTint, spectrogramOpacity: spectrogramOpacity)
    }
}
