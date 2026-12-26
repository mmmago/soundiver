import AppKit

/// What the zoom buttons and the side panel ask of the universe's AppKit view.
@MainActor
final class UniverseCommands {
    weak var view: UniverseNSView?

    func zoomIn() { view?.zoom(by: 1.6) }
    func zoomOut() { view?.zoom(by: 1 / 1.6) }
    func fit() { view?.fit(animated: true) }
    func reveal(_ id: Int64) { view?.reveal(id) }
    func setCovered(_ panel: String, _ isCovered: Bool) { view?.setCovered(panel, isCovered) }
}
