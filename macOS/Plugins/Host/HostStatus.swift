/// What the Host is waiting for, or that it plays.
enum HostStatus {
    /// The DAW doesn't ask it for any sound: stopped, or a track that it leaves out.
    case notRunning
    case appClosed
    /// The sampler of the app is silent.
    case ready
    case receiving

    var title: String {
        switch self {
        case .notRunning: "Not running"
        case .appClosed: "Soundiver is closed"
        case .ready: "Ready"
        case .receiving: "Receiving"
        }
    }
}
