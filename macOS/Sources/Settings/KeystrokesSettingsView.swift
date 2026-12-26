import SwiftUI

/// Every key of the app: those that can be changed, with their shortcut, then the others and those of the mouse.
struct KeystrokesSettingsView: View {
    @Bindable var model: AppModel
    let recorder: KeyRecorder

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    Button("Reset All", action: recorder.resetAll)
                        .disabled(!recorder.keys.hasCustom)
                } label: {
                    Text("Shortcuts of the main window")
                    Text("Click a shortcut, then type the new one, with modifiers if you like. Esc cancels.")
                }
            }
            ForEach(KeyActionGroup.allCases) { group in
                Section(group.rawValue) {
                    ForEach(group.actions) { action in
                        VStack(alignment: .leading, spacing: 8) {
                            LabeledContent {
                                ShortcutRecorder(action: action, recorder: recorder)
                            } label: {
                                Text(action.title)
                                Text(action.explanation)
                            }
                            if let problem = recorder.problem, problem.action == action {
                                ShortcutConflictView(problem: problem, recorder: recorder)
                            }
                        }
                    }
                    if group == .playback { JumpLengthRow(seconds: $model.jumpSeconds) }
                }
            }
            fixedSection("Fixed Keys", FixedKeystroke.keyboard)
            fixedSection("With the Mouse", FixedKeystroke.mouse)
        }
        .formStyle(.grouped)
    }

    private func fixedSection(_ title: String, _ keystrokes: [FixedKeystroke]) -> some View {
        Section(title) {
            ForEach(keystrokes) { keystroke in
                LabeledContent(keystroke.title) {
                    Text(keystroke.keys).monospaced()
                }
            }
        }
    }
}
