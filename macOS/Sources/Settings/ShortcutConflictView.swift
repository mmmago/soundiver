import SwiftUI

/// Under an action, when the shortcut typed for it is already used: what has it, and whether to take it anyway.
struct ShortcutConflictView: View {
    let problem: KeyRecorder.Problem
    let recorder: KeyRecorder

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
                .accessibilityLabel("Conflict")
            Text(message)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if case .used = problem.conflict {
                Button("Replace", action: recorder.replace)
                Button("Cancel", action: recorder.cancel)
            } else {
                Button("OK", action: recorder.cancel)
            }
        }
    }

    private var message: String {
        switch problem.conflict {
        case .reserved(let reason): return "\(reason) Choose another shortcut for “\(problem.action.title)”."
        case .used(let actions):
            let names = actions.map { "“\($0.title)”" }.formatted(.list(type: .and))
            return "\(problem.shortcut.title) is already used by \(names), which would be left without a shortcut."
        }
    }
}
