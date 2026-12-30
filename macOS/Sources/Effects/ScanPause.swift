/// How often what a scan finds is shown and saved: not after each plugin.
struct ScanPause {
    enum Step { case show, save }

    private var shown = ContinuousClock.now, saved = ContinuousClock.now

    /// Whether it's time for it, which starts the next pause.
    mutating func isOver(_ step: Step) -> Bool {
        let now = ContinuousClock.now
        switch step {
        case .show:
            guard now - shown >= .seconds(1) else { return false }
            shown = now
        case .save:
            guard now - saved >= .seconds(5) else { return false }
            saved = now
        }
        return true
    }
}
