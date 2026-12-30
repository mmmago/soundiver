import SwiftUI

struct SettingsView: View {
    /// The same for every tab, so that the window keeps its size. Routing needs the most room.
    private static let size = CGSize(width: 760, height: 480)

    @Bindable var model: AppModel
    @State private var recorder: KeyRecorder

    init(model: AppModel) {
        self.model = model
        _recorder = State(initialValue: KeyRecorder(keys: model.keys))
    }

    var body: some View {
        TabView(selection: $model.settingsTab) {
            Tab("Spot Settings", systemImage: "arrow.up.forward.app", value: SettingsTab.spot) {
                SpotSettingsView(model: model, recorder: recorder)
                    .frame(width: Self.size.width, height: Self.size.height)
            }
            Tab("Player", systemImage: "waveform", value: SettingsTab.player) {
                PlayerSettingsView(model: model)
                    .frame(width: Self.size.width, height: Self.size.height)
            }
            Tab("Edit", systemImage: "slider.horizontal.3", value: SettingsTab.edit) {
                EditSettingsView(model: model)
                    .frame(width: Self.size.width, height: Self.size.height)
            }
            Tab("Routing", systemImage: "hifispeaker.2", value: SettingsTab.routing) {
                // Opens on the format of what is being listened to.
                RoutingSettingsView(routing: model.routing, format: model.channelLayout ?? .stereo)
                    .frame(width: Self.size.width, height: Self.size.height)
            }
            Tab("Sampler", systemImage: "pianokeys", value: SettingsTab.sampler) {
                SamplerSettingsView(sampler: model.sampler)
                    .frame(width: Self.size.width, height: Self.size.height)
            }
            Tab("Transcription", systemImage: "captions.bubble", value: SettingsTab.transcription) {
                TranscriptionSettingsView(model: model)
                    .frame(width: Self.size.width, height: Self.size.height)
            }
            Tab("Database", systemImage: "cylinder.split.1x2", value: SettingsTab.database) {
                DatabaseSettingsView(model: model)
                    .frame(width: Self.size.width, height: Self.size.height)
            }
            Tab("Appearance", systemImage: "paintbrush", value: SettingsTab.appearance) {
                AppearanceSettingsView(model: model)
                    .frame(width: Self.size.width, height: Self.size.height)
            }
            Tab("Keystrokes", systemImage: "keyboard", value: SettingsTab.keystrokes) {
                KeystrokesSettingsView(model: model, recorder: recorder)
                    .frame(width: Self.size.width, height: Self.size.height)
            }
        }
        .onChange(of: model.settingsTab) { recorder.cancel() }
        // Closed, or another window in front: the keys are for it.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { recorder.windowResignedKey($0.object as? NSWindow) }
        // macOS draws the labels of its bordered buttons in gray: they'd look disabled.
        .buttonStyle(BarButtonStyle())
        .tint(model.effectiveAccentColor.color)
        .environment(\.customAccentColor, model.effectiveAccentColor)
        .environment(\.waveformHighlightColor, model.effectiveWaveformHighlightColor)
    }
}
