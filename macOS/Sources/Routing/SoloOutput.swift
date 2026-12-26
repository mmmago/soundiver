/// Where a soloed channel is heard when it isn't soloed in place (settings tab "Player").
enum SoloOutput: Hashable, Sendable {
    /// Both outputs of the interface's stereo pair, as a mono sound is.
    case stereoPair
    /// One output of the interface, from 0.
    case output(Int)

    /// -1 is the stereo pair, as saved in `UserDefaults`.
    init(savedValue: Int) {
        self = savedValue < 0 ? .stereoPair : .output(savedValue)
    }

    var savedValue: Int {
        switch self {
        case .stereoPair: -1
        case .output(let index): index
        }
    }

    func outputs(on device: OutputDevice?) -> [Int] {
        switch self {
        case .stereoPair: device?.stereoPair ?? [0, 1]
        case .output(let index): [index]
        }
    }
}
