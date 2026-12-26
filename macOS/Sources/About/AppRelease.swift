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
        AppRelease(version: "1.0", date: nil, notes: """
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
