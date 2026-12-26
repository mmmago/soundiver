import AppKit
import SwiftUI

/// A control that can be drawn elsewhere than where it's set, while something moves it.
protocol MotionFollower: NSView {
    /// nil: where it's set.
    var motion: ControlMotion? { get set }
}

/// What moves a control, given to it through the environment.
struct MotionSource: Equatable {
    let motion: SamplerMotion
    let target: SamplerTarget

    static func == (a: Self, b: Self) -> Bool { a.motion === b.motion && a.target == b.target }

    @MainActor func move(_ view: some MotionFollower) { motion.follow(target, by: view) { [weak view] in view?.motion = $0 } }
}

extension EnvironmentValues {
    @Entry var motionSource: MotionSource?
}
