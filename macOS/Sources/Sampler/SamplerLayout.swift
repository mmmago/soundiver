import Foundation
import Observation

/// Where the modules of the sampler's window are, as the user put them. Kept from one launch to the next.
@Observable @MainActor
final class SamplerLayout {
    private(set) var arrangement: SamplerArrangement { didSet { if arrangement != oldValue { save() } } }
    /// The modules are covered by their names, and dragged.
    var isArranging = false

    @ObservationIgnored private var undoSteps: [SamplerArrangement] = []
    @ObservationIgnored private var redoSteps: [SamplerArrangement] = []
    /// nil: nothing is read nor saved, for the tests.
    @ObservationIgnored private let defaults: UserDefaults?
    private static let key = "samplerLayout"

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        arrangement = defaults?.data(forKey: Self.key).flatMap(Self.decode) ?? SamplerArrangement()
    }

    /// nil when it can't be shown.
    static func decode(_ data: Data) -> SamplerArrangement? {
        guard var saved = try? JSONDecoder().decode(SamplerArrangement.self, from: data), let tile = saved.tile.normalized, tile.isValid else { return nil }
        saved.tile = tile
        return saved
    }

    private func save() {
        if arrangement == SamplerArrangement() { defaults?.removeObject(forKey: Self.key) } else { defaults?.set(try? JSONEncoder().encode(arrangement), forKey: Self.key) }
    }

    var isStandard: Bool { arrangement == SamplerArrangement() }

    // MARK: Changes

    /// `from`: how it was, when it's the end of a drag.
    func set(_ new: SamplerArrangement, from start: SamplerArrangement? = nil) {
        let old = start ?? arrangement
        arrangement = new
        guard new != old else { return }
        undoSteps.append(old)
        redoSteps = []
    }

    /// While a bar is dragged: not a step yet.
    func preview(_ new: SamplerArrangement) { if new != arrangement { arrangement = new } }

    func hide(_ module: SamplerModule) {
        guard module.canBeHidden, let new = arrangement.with(arrangement.tile.removing(module)) else { return }
        set(new)
    }

    /// Where it goes the best among the places that leave the window on the screen. false: there's none.
    @discardableResult func add(_ module: SamplerModule, _ state: SamplerModuleState, largest: CGSize) -> Bool {
        guard arrangement.hiddenModules.contains(module) else { return false }
        for new in arrangement.adding(module) {
            let least = SamplerTiling(new, state).minimum
            guard least.width <= largest.width, least.height <= largest.height else { continue }
            set(new)
            return true
        }
        return false
    }

    /// Everything where it was at first, and as large.
    func reset() { set(SamplerArrangement()) }

    @discardableResult func undo() -> Bool {
        guard let last = undoSteps.popLast() else { return false }
        redoSteps.append(arrangement)
        arrangement = last
        return true
    }

    @discardableResult func redo() -> Bool {
        guard let last = redoSteps.popLast() else { return false }
        undoSteps.append(arrangement)
        arrangement = last
        return true
    }
}
