import SwiftUI

/// A button that shows the shortcut of an action; clicked, it takes the next key pressed. Esc, or another click, cancels.
struct ShortcutRecorder: View {
    let action: KeyAction
    let recorder: KeyRecorder

    private var isRecording: Bool { recorder.recording == action }
    private var shortcut: KeyShortcut? { recorder.keys[action] }

    var body: some View {
        HStack(spacing: 8) {
            if isRecording {
                Button("Remove") { recorder.remove(action) }
                    .disabled(shortcut == nil)
                    .help("Leave “\(action.title)” without a shortcut")
            } else {
                Button("Reset to \(action.standard.title)", systemImage: "arrow.clockwise") { recorder.propose(action.standard, for: action) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    // Kept in the layout, so that showing it doesn't move the row.
                    .opacity(recorder.keys.isCustom(action) ? 1 : 0)
                    .allowsHitTesting(recorder.keys.isCustom(action))
                    .accessibilityHidden(!recorder.keys.isCustom(action))
                    .help("Reset to \(action.standard.title)")
            }
            Button {
                recorder.toggle(action)
            } label: {
                Text(isRecording ? "Type a Shortcut" : shortcut?.title ?? "None")
                    .monospaced(!isRecording && shortcut != nil)
                    .foregroundStyle(isRecording || shortcut != nil ? .primary : .secondary)
                    .frame(width: 110)
            }
            .buttonStyle(BarButtonStyle(isOn: isRecording))
            .accessibilityLabel(isRecording ? "Type a shortcut" : "\(action.title): \(shortcut?.title ?? "no shortcut")")
        }
        .onDisappear { if isRecording { recorder.cancel() } }
    }
}
