/// Arguments for programs that are often used, chosen in Settings > Edit or with the piano left of the pitch slider.
struct PitchProgramPreset: Identifiable, Hashable {
    let name: String
    /// The start of its executable's name ("rubberband" is also "rubberband-r3"), see `matches`.
    let program: String
    let arguments: String

    var id: String { name }

    static let all = [
        // Its two engines: R3 takes about 9 times longer than R2. -T is the tempo, a multiple of the speed.
        PitchProgramPreset(name: "Rubber Band: Finer", program: "rubberband", arguments: "-3 -q -T {speed} -p {semitones} {input} {output}"),
        PitchProgramPreset(name: "Rubber Band: Faster", program: "rubberband", arguments: "-2 -q -T {speed} -p {semitones} {input} {output}"),
        PitchProgramPreset(name: "SoX", program: "sox", arguments: "{input} {output} pitch {cents} tempo {speed}"),
    ]

    /// What a program without presets is run with: a script can be written for it.
    static let plainArguments = "{input} {output} {semitones}"

    /// Whether it's for the executable of this name: "rubberband", "rubberband-r3", "Rubberband 4", but not "rubberbander".
    func matches(_ executable: String) -> Bool {
        guard let range = executable.range(of: program, options: [.caseInsensitive, .anchored]) else { return false }
        return executable[range.upperBound...].first?.isLetter != true
    }

    /// Those of this program only: none for one that isn't known.
    static func presets(for executable: String) -> [PitchProgramPreset] {
        all.filter { $0.matches(executable) }
    }

    /// The arguments `executable` is run with, when it has been given `arguments`: never those of another program's preset.
    static func arguments(_ arguments: String, for executable: String) -> String {
        let presets = presets(for: executable)
        let isForAnother = arguments.isEmpty || all.contains { $0.arguments == arguments && !$0.matches(executable) }
        return isForAnother ? presets.first?.arguments ?? plainArguments : arguments
    }
}
