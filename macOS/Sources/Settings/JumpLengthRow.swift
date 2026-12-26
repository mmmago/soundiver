import SwiftUI

/// How far `KeyAction.jumpBackward` and `jumpForward` move the playhead.
struct JumpLengthRow: View {
    @Binding var seconds: Double

    var body: some View {
        LabeledContent {
            HStack(spacing: 6) {
                TextField("Jump length", value: $seconds, format: SecondsFormat())
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 70)
                Text("s").foregroundStyle(.secondary)
                Stepper("Jump length", value: $seconds, in: AppModel.jumpLengths, step: 0.5)
                    .labelsHidden()
            }
        } label: {
            Text("Jump length")
            Text("In seconds of the sound, such as 0.5 or 10.")
        }
    }
}
