import Foundation

/// What was done to the sound shown in a tab, given back with it when the tab comes back: gain, pitch, speed, clip gain and pitch lines,
/// "Convert to", MS, pan and width, the selected portions, the playhead, the solo, and what ⌘Z undoes. The effects are the tab's own (`BrowserTab.effects`).
struct TabSound {
    let fileID: Int64
    let settings: AudioSettings
    let portions: Portions
    let portionsCursor: Int?
    let cursor: Int
    let soloChannels: Set<Int>
    let undoSteps: [EditStep]
    let redoSteps: [EditStep]

    /// `settings` with the tab's. The pitch engine and "Keep length" are the app's, the channels of the file are read again.
    func applied(to settings: AudioSettings) -> AudioSettings {
        var next = settings
        next.semitones = self.settings.semitones
        next.speedChange = self.settings.speedChange
        next.gain = self.settings.gain
        next.clipGain = self.settings.clipGain
        next.pitchLine = self.settings.pitchLine
        next.format = self.settings.format
        next.decodesMS = self.settings.decodesMS
        next.pan = self.settings.pan
        next.width = self.settings.width
        return next
    }
}
