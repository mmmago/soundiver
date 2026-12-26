import SwiftUI

/// What the effects ask and say, in the window of the chain it's about: the name of a preset, and what went wrong.
struct EffectAlerts: ViewModifier {
    @Bindable var model: AppModel
    let isSampler: Bool

    private var isHere: Bool { (model.alertedChain.map { $0 !== model.effects } ?? false) == isSampler }

    private func here(_ isPresented: Binding<Bool>) -> Binding<Bool> {
        Binding { isHere && isPresented.wrappedValue } set: { if isHere { isPresented.wrappedValue = $0 } }
    }

    func body(content: Content) -> some View {
        content
            .alert("Save FX Preset", isPresented: here($model.isSavingEffectPreset)) {
                TextField("Name", text: $model.newEffectPresetName)
                Button("Save", action: model.saveEffectPreset)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The effects of the chain, in order, with their settings. A preset with the same name is replaced.")
            }
            .alert("Effects", isPresented: here($model.isShowingEffectError), presenting: model.effectError) { _ in
            } message: { error in
                Text(error)
            }
    }
}
