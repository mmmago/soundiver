import AppKit
import Observation

/// What the window of the Host shows.
@MainActor @Observable
final class HostModel {
    var strip = SamplerRenderer.master { didSet { if strip != oldValue { stripChanged(strip) } } }
    /// Of the track of the DAW.
    var speakers: [Speaker] = [.left, .right]
    private(set) var names = Array(repeating: "", count: SamplerRenderer.trackCount)
    private(set) var status = HostStatus.notRunning
    /// Of the sampler. Empty while the app isn't playing.
    private(set) var sent: [Speaker] = []
    private(set) var latency = 0.0
    @ObservationIgnored var stripChanged: (Int) -> Void = { _ in }

    /// `isRunning`: the DAW asks for sound.
    func update(_ reader: SamplerLinkReader?, isRunning: Bool) {
        guard let reader else { return }
        let names = (0..<SamplerRenderer.trackCount).map(reader.link.name), isReceiving = isRunning && reader.status == .receiving, rate = Double(bitPattern: reader.link[.sampleRate])
        let sent = isReceiving ? SamplerLink.speakers(reader.link[.speakers]) : [], latency = isReceiving && rate > 0 ? (Double(reader.latency) / rate * 1000).rounded() : 0
        if names != self.names { self.names = names }
        let status: HostStatus = isReceiving ? .receiving : !isRunning ? .notRunning : isAppOpen ? .ready : .appClosed
        if status != self.status { self.status = status }
        if sent != self.sent { self.sent = sent }
        if latency != self.latency { self.latency = latency }
    }

    func title(of strip: Int) -> String {
        guard strip < SamplerRenderer.trackCount else { return "Master" }
        return names[strip].isEmpty ? "Track \(strip + 1)" : "Track \(strip + 1): \(names[strip])"
    }

    /// The speakers of the sampler that the track doesn't have.
    func leftOut(_ levels: HostLevels) -> [Speaker] {
        guard !sent.isEmpty else { return [] }
        let packed = SamplerLink.packed(sent)
        return sent.indices.filter { channel in speakers.indices.allSatisfy { levels.level(packed, $0, channel) == 0 } }.map { sent[$0] }
    }

    private var isAppOpen: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: AppIdentity.bundleIdentifier).isEmpty }

    func openApp() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: AppIdentity.bundleIdentifier) else { return NSSound.beep() }
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }
}
