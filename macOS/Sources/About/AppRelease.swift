import Foundation

/// One released version, listed in the About window.
struct AppRelease: Identifiable {
    let version: String
    let date: Date?
    /// Markdown: headings, (nested) bullet lists and paragraphs, see `ReleaseNoteBlock`.
    let notes: String

    var id: String { version }

    /// Most recent first. The one being prepared has no date until it's out.
    static let all: [AppRelease] = [
        AppRelease(version: "1.1", date: nil, notes: """
            - **Spot** to Cubase (12 and later) and DaVinci Resolve Studio (21.1 and later). Not tested with Resolve itself on Windows yet.
            - **Draw** the clip gain and the pitch with a pencil: V while ⌘ or ⌥ is held (Ctrl or Alt on Windows). A new button under the waveform shows or hides their lines.
            - **Columns**: over 45 to choose from, such as timecode, scene, take, library or loudness, with presets and your own.
            - **Folders**: drop them on the sidebar to add them, or exclude some from a database.
            - **Listen**: skip the silence at the start (⇧Space, or always), reset the pitch with each sound, and zoom the height of the waveform with ⌘-drag (Ctrl-drag on Windows) on the gain fader.
            - **Transcribe** mono sounds too, with their new "M". "Search transcript" is now above the waveform.
            - **Disk space**: see what the library and the spotted files take, move them elsewhere, and choose how long spotted files are kept. For slow disks, waveforms can be drawn only for the sounds you select.
            - **Faster**: "+ FX" opens at once, even with hundreds of plug-ins, and playing takes half as much of the processor.
            - **Fixed**: "Don't warn me again", when a database is removed, turned off another warning.
            - **Fixed on Windows**: the dots of Universe weren't drawn, moved columns went back to their old places, and Cubase said that the Sampler and Host plug-ins didn't answer.
            """),
        AppRelease(version: "1.0", date: Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 26)), notes: """
            The first version, for macOS and Windows.

            - **Search** your folders and disks of sounds by name, description, folder and category, in as many tabs as you like.
            - **Spot** to Pro Tools, Ableton Live, REAPER, Premiere Pro, SoundCraft, and Logic Pro on macOS.
            - **Shape** a sound before it goes: gain and pitch drawn over the waveform, speed, format, pan, width and your own effects. Your files are never changed.
            - **Transcribe** speech on your own computer, and search what is said.
            - **Sampler**: eight tracks, loops, grains, modulations and a surround panner up to 7.1.
            - **Plug-ins**: the Sampler and the Host, in your DAW.
            - **Universe**: every sound is a dot, next to those that sound like it.
            """)
    ]

    /// Numeric, component by component ("1.1.1" > "1.1", "1.10" > "1.9").
    static func isVersion(_ a: String, newerThan b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}
