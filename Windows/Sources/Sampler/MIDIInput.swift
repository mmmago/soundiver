import Foundation
import Observation
import SDPlatform
import SoundiverKit

/// The MIDI devices of the computer, as they come and go, and what those chosen send. Only once `start` was called: with the sampler's window.
@MainActor @Observable
final class MIDIInput {
    private(set) var sources: [MIDISource] = []
    private(set) var error: String?
    var choice: MIDIChoice {
        didSet {
            guard choice != oldValue else { return }
            choiceChanged(choice)
            connect()
        }
    }
    @ObservationIgnored var choiceChanged: (MIDIChoice) -> Void = { _ in }
    @ObservationIgnored var received: (MIDIMessage) -> Void = { _ in }

    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private var places: [Int32: Int] = [:]
    @ObservationIgnored private var connected: [Int32: Port] = [:]
    @ObservationIgnored private var names: String?

    /// An open device: Windows gives its messages one by one, on a thread of its own.
    private final class Port {
        private let received: @Sendable (MIDIMessage) -> Void
        private var input: OpaquePointer?

        init?(_ place: Int, _ received: @escaping @Sendable (MIDIMessage) -> Void) {
            self.received = received
            input = sd_midi_open(Int32(place), Unmanaged.passUnretained(self).toOpaque()) { user, bytes in
                // The first byte is in the low bits: as a word of MIDI 1.0, it comes first.
                let word = 2 << 28 | (bytes & 0xFF) << 16 | (bytes >> 8 & 0x7F) << 8 | bytes >> 16 & 0x7F
                if let message = MIDIMessage(word: word) { Unmanaged<Port>.fromOpaque(user!).takeUnretainedValue().received(message) }
            }
            if input == nil { return nil }
        }
        deinit { if let input { sd_midi_close(input) } }
    }

    init(choice: MIDIChoice) { self.choice = choice }

    func start() {
        guard watch == nil else { return }
        refresh()
        // Windows doesn't say when one comes or goes.
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                self?.refresh()
            }
        }
    }

    func stop() {
        watch?.cancel()
        watch = nil
        connected = [:]
        names = nil
    }

    private func refresh() {
        let names = String(taking: sd_midi_inputs()) ?? ""
        guard names != self.names else { return }
        self.names = names
        // They're only known by their name, and by which one of those with the same name.
        places = [:]
        var seen: [String: Int] = [:]
        sources = names.split(separator: "\n").enumerated().map { place, name in
            let name = String(name), number = seen[name, default: 0]
            seen[name] = number + 1
            let id = Int32(truncatingIfNeeded: "\(name)\n\(number)".utf8.reduce(5381) { $0 &* 33 &+ Int($1) })
            places[id] = place
            return MIDISource(id: id, name: name)
        }
        // Another place may be another device: all of them are opened again.
        if !connected.isEmpty { received(.allNotesOff) }
        connected = [:]
        connect()
    }

    private func connect() {
        guard watch != nil || names != nil else { return }
        let wanted = places.filter { id, _ in
            switch choice {
            case .all: true
            case .none: false
            case .source(let source): source.id == id
            }
        }
        for id in connected.keys where wanted[id] == nil {
            connected[id] = nil
            // The release of its keys won't come.
            received(.allNotesOff)
        }
        var refused: [String] = []
        for (id, place) in wanted where connected[id] == nil {
            connected[id] = Port(place) { [weak self] message in DispatchQueue.main.async { MainActor.assumeIsolated { self?.received(message) } } }
            if connected[id] == nil, let source = sources.first(where: { $0.id == id }) { refused.append(source.name) }
        }
        error = refused.isEmpty ? nil : "\(refused.joined(separator: ", ")) can't be opened: another app may be using it"
    }
}
