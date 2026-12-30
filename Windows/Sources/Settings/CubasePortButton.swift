import SoundiverKit

/// Adds the MIDI port for Cubase to Windows, or takes it out.
struct CubasePortButton: View {
    @State private var isInstalled = CubasePort.isInstalled
    @State private var isBusy = false
    @State private var problem: String?

    var body: some View {
        Button(isInstalled ? "Remove MIDI Port" : "Add MIDI Port") {
            isBusy = true
            Task {
                do { if try await CubasePort.install(removes: isInstalled), !isInstalled { SpotTarget.cubase.prepareExtension() } } catch { problem = error.localizedDescription }
                isInstalled = CubasePort.isInstalled
                isBusy = false
            }
        }
        .disabled(isBusy)
        .alert("Set Up Cubase", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) {
        } message: {
            Text(problem ?? "")
        }
    }
}
