import SwiftUI

struct AppearanceSettingsView: View {
    @Bindable var model: AppModel

    private var rowScaleText: String { model.fileRowScale.formatted(.percent.precision(.fractionLength(0))) }
    private var spectrogramOpacityText: String { model.spectrogramOpacity.formatted(.percent.precision(.fractionLength(0))) }

    var body: some View {
        Form {
            Picker("Appearance", selection: $model.appearanceMode) {
                ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Meter style", selection: $model.meterStyle) {
                ForEach(MeterStyle.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .help("Classic: plain bars. Analog: lamps that glow and fade like bulbs.")
            LabeledContent("Files list vertical height") {
                HStack(spacing: 8) {
                    Slider(value: $model.fileRowScale, in: AppModel.fileRowScales) { Text("Files list vertical height") }
                        .labelsHidden()
                        .frame(width: 200)
                        .accessibilityValue(rowScaleText)
                    Text(rowScaleText)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
            }
            ColorSettingRow(title: "Accent color", color: $model.accentColor, fallback: .defaultAccent)
            ColorSettingRow(title: "Waveforms", color: $model.waveformColor, fallback: .defaultWaveform)
            ColorSettingRow(title: "Waveform selection", color: $model.waveformHighlightColor, fallback: .defaultWaveformHighlight)
            ColorSettingRow(title: "Spectrogram tint", color: $model.spectrogramColor, fallback: .defaultSpectrogram)
            LabeledContent("Spectrogram opacity") {
                HStack(spacing: 8) {
                    Slider(value: $model.spectrogramOpacity, in: AppModel.spectrogramOpacities) { Text("Spectrogram opacity") }
                        .labelsHidden()
                        .frame(width: 200)
                        .accessibilityValue(spectrogramOpacityText)
                    Text(spectrogramOpacityText)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
            }
            .help("The spectrogram is shown behind the waveform with the button under its right end.")
            WaveformPreview(waveColor: model.effectiveWaveformColor, highlightColor: model.effectiveWaveformHighlightColor,
                            spectrogramTint: model.effectiveSpectrogramColor, spectrogramOpacity: model.spectrogramOpacity)
        }
        .formStyle(.grouped)
    }
}
