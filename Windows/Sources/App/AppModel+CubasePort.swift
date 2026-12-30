import SoundiverKit

extension AppModel {
    /// Windows asks for an administrator. What comes next is said in an alert.
    func addCubasePort() {
        Task {
            do {
                guard try await CubasePort.install() else { return }
                SpotTarget.cubase.prepareExtension()
                spotSetup = CubaseError.portAdded
            } catch {
                spotSetup = SpotSetup(title: "Set Up Cubase", message: error.localizedDescription)
            }
            isShowingSpotSetup = true
        }
    }
}
