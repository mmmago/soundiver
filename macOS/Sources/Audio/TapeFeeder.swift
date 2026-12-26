import AVFoundation

/// Gives the player what a `TapeReader` reads, on its own queue, only a little ahead: the speed changes as it's heard.
final class TapeFeeder: @unchecked Sendable {
    private let queue = DispatchQueue(label: "Soundiver.tape", qos: .userInteractive)
    /// On the queue.
    private let reader: TapeReader
    private let node: AVAudioPlayerNode
    private let blockFrames: Int
    private let wantedAhead: Int
    private var ahead = 0
    private var scheduled = 0

    /// Where the tape was at the end of a block, and how many frames the player had been given by then.
    private struct Mark {
        let played: Int
        let position: Double
        let speed: Double
    }
    private let lock = NSLock()
    private var cancelled = false
    /// The last ones, the first being where what is heard started.
    private var marks: [Mark]

    init(reader: TapeReader, node: AVAudioPlayerNode, sampleRate: Double) {
        self.reader = reader
        self.node = node
        blockFrames = max(1, Int(sampleRate * 0.01))
        wantedAhead = Int(sampleRate * 0.08)
        marks = [Mark(played: 0, position: reader.position, speed: reader.speed)]
    }

    /// The first blocks are ready before playback starts.
    func start() { queue.sync { feed() } }

    func turn(forward: Bool) { queue.async { self.reader.forward = forward } }

    func setClipGain(_ clipGain: ClipGain) { queue.async { self.reader.clipGain = clipGain } }

    func setImage(_ image: StereoImage) { queue.async { self.reader.image = image } }

    func cancel() { lock.withLock { cancelled = true } }

    /// Where the tape is once the player has played `played` frames, and its speed there.
    func state(at played: Int) -> (position: Double, speed: Double) {
        lock.withLock {
            guard let next = marks.firstIndex(where: { $0.played >= played }) else { return (marks.last!.position, marks.last!.speed) }
            let end = marks[next]
            guard next > 0 else { return (end.position, end.speed) }
            let start = marks[next - 1]
            let share = Double(played - start.played) / Double(end.played - start.played)
            return (start.position + share * (end.position - start.position), start.speed + share * (end.speed - start.speed))
        }
    }

    private func feed() {
        while ahead < wantedAhead, !lock.withLock({ cancelled }), let block = reader.next(blockFrames) {
            let count = Int(block.frameLength)
            ahead += count
            scheduled += count
            let mark = Mark(played: scheduled, position: reader.position, speed: reader.speed)
            lock.withLock {
                guard !cancelled else { return }
                marks.append(mark)
                if marks.count > 100 { marks.removeFirst(marks.count - 100) }
                node.scheduleBuffer(block, completionCallbackType: .dataConsumed) { [weak self] _ in
                    guard let self else { return }
                    self.queue.async {
                        self.ahead -= count
                        self.feed()
                    }
                }
            }
        }
    }
}
