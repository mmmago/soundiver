import SwiftUI

/// Where the surround panel is over the modules: beside the master, as high as the mixer or higher, and never over its button.
struct SurroundOverlay: View {
    let model: AppModel
    /// nil: folded, or hidden.
    let mixer: CGRect?
    let effects: CGRect?
    let size: CGSize

    var body: some View {
        let frame = Self.frame(master: model.sampler.surround.masterFrame, mixer: mixer, effects: effects, in: size)
        SurroundPanelHost(model: model)
            .frame(width: frame.width, height: frame.height)
            .offset(x: frame.minX, y: frame.minY)
    }

    /// The least height is that of its controls. Its width follows: the room is a square.
    nonisolated static let least: CGFloat = 340
    private nonisolated static let gap: CGFloat = 8

    /// That of the master when the effects end where it does, so that the button is in the middle under it. Otherwise nil: at their end.
    nonisolated static func buttonWidth(master: CGRect?, effects: CGRect) -> CGFloat? {
        guard let master, abs(master.maxX - effects.maxX) < 2, master.width < effects.width / 2 else { return nil }
        return master.width
    }

    /// The mixer under everything: at the left of the master, over the tracks. At a side: beside all of it. Without it: at the end of the effects.
    nonisolated static func frame(master: CGRect?, mixer: CGRect?, effects: CGRect?, in size: CGSize) -> CGRect {
        let isAtSide = mixer.map { mixer in master.map { $0.width > mixer.width * 0.9 } ?? false } ?? false
        let height = min(size.height, isAtSide ? least : max(least, (mixer?.height ?? 0) - SamplerModuleSpec.title - 6))
        let width = min(SurroundPanel.width(height: height), size.width)
        let left: CGFloat
        if let mixer, isAtSide {
            let before = mixer.minX - gap, after = size.width - mixer.maxX - gap
            left = before >= after ? max(0, before - width) : min(mixer.maxX + gap, size.width - width)
        } else {
            let end = mixer.map { mixer in (master?.minX).map { $0 - gap } ?? mixer.maxX } ?? effects?.maxX ?? size.width
            // Never cut, even if it's over the master: it has its own cross.
            left = max(0, min(end, size.width) - width)
        }
        let bottom = min(size.height, max(mixer?.maxY ?? size.height, height))
        let frame = CGRect(x: left, y: bottom - height, width: width, height: height)
        // Over the effects, or under them. In a window too low for both, the cross and Esc still close it.
        guard let effects, frame.intersects(effects) else { return frame }
        if effects.minY - gap >= height { return frame.offsetBy(dx: 0, dy: effects.minY - gap - frame.maxY) }
        if effects.maxY + gap + height <= size.height { return frame.offsetBy(dx: 0, dy: effects.maxY + gap - frame.minY) }
        return frame
    }
}
