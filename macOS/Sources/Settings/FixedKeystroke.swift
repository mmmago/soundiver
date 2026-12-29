/// A key or a gesture that can't be changed, only shown in Settings, "Keystrokes".
struct FixedKeystroke: Identifiable {
    let keys: String
    let title: String

    var id: String { keys + title }

    static let keyboard = [
        FixedKeystroke(keys: "↑ ↓", title: "Previous or next sound of the list"),
        FixedKeystroke(keys: "← → ↑ ↓", title: "Move in the Universe or the sidebar, while they have the keyboard"),
        FixedKeystroke(keys: "← →", title: "Sampler: previous or next track, then the master"),
        FixedKeystroke(keys: "⌫", title: "Sampler: take the sounds of the selected tracks out"),
        FixedKeystroke(keys: "Esc", title: "Sampler: stop wiring an LFO or an ENV, or close its window"),
        FixedKeystroke(keys: "⌘Q", title: "Sampler: does nothing, so that its sounds aren't lost by accident"),
        FixedKeystroke(keys: "⌘V ⌥V", title: "Mouse over the waveform: take the pencil, or put it away"),
        FixedKeystroke(keys: "↩", title: "From “Search transcript”, back to the waveform"),
        FixedKeystroke(keys: "Esc", title: "Empty a search field, then leave it"),
    ]

    static let mouse = [
        FixedKeystroke(keys: "⌘-drag", title: "Waveform: select one more portion"),
        FixedKeystroke(keys: "⌘-click", title: "Waveform: remove a portion, or add a point on the clip gain line, or on the pitch line that is shown"),
        FixedKeystroke(keys: "⌘-drag", title: "Waveform, on the clip gain or pitch line: bend it between two points"),
        FixedKeystroke(keys: "⇧-drag", title: "Waveform, on the clip gain or pitch line: move the part between two points, or the whole line past its ends"),
        FixedKeystroke(keys: "⌥-click", title: "Waveform: add a point on the pitch line, remove a point, or put a bent part of the clip gain line back straight"),
        FixedKeystroke(keys: "⇧-drag", title: "Waveform: move a point without changing its time"),
        FixedKeystroke(keys: "⌘-drag, ⌥-drag", title: "Waveform, with the pencil: draw the clip gain, or the pitch (click: add a point there)"),
        FixedKeystroke(keys: "⌘-scroll", title: "Waveform and Universe: zoom"),
        FixedKeystroke(keys: "⇧-click", title: "Channel names: solo more than one"),
        FixedKeystroke(keys: "⌥-click", title: "Faders and sliders: reset"),
        FixedKeystroke(keys: "⌘-drag", title: "Pan knob: stereo width"),
        FixedKeystroke(keys: "⌘-drag", title: "Gain fader: height of the waveform, without changing the sound"),
        FixedKeystroke(keys: "Drag", title: "Sampler, tracks of the mixer: change their order"),
        FixedKeystroke(keys: "⇧-click, ⌘-click", title: "Sampler, tracks of the mixer: select more than one"),
        FixedKeystroke(keys: "⌘-drag, ⌘-click", title: "Sampler: bend the line of a fade (⌥-click: straight again)"),
        FixedKeystroke(keys: "Drag", title: "Sampler, with “REGION” on: select one more region, or move an end of one"),
        FixedKeystroke(keys: "⌘-click, ⌥-click", title: "Sampler, with “REGION” on: remove a region"),
        FixedKeystroke(keys: "Click, ⌘-click", title: "Sampler, lines and ENVs: add a point on the line, or off it (⌥-click: remove a point)"),
        FixedKeystroke(keys: "⌘-drag", title: "Sampler, lines and ENVs: bend the line between two points (⌥-click: straight again)"),
        FixedKeystroke(keys: "⇧-drag", title: "Sampler, lines and ENVs: move the part between two points, or the whole line from anywhere off it"),
        FixedKeystroke(keys: "⌘-drag", title: "Sampler, range of an LFO: move only one end"),
        FixedKeystroke(keys: "⇧-drag", title: "Sampler, range of an LFO: move both ends together"),
        FixedKeystroke(keys: "⌥-click", title: "Sampler, range of an LFO: the whole travel"),
        FixedKeystroke(keys: "⌘-click", title: "Power button of an effect: remove it"),
        FixedKeystroke(keys: "⇧-click, ⌘-click", title: "List: select more than one sound"),
        FixedKeystroke(keys: "⇧-click, ⌘-click", title: "Tabs: select more than one, to close them together"),
    ]
}
