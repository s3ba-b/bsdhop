import Foundation

/// Talks to the agent in FreeBSD over the second serial port.
@MainActor
final class AgentClient {
    /// The machine's ends of the port.
    let machineInput: FileHandle
    let machineOutput: FileHandle

    private(set) var isReady = false
    /// Called with every frame that belongs to a command.
    var onFrame: (@MainActor (Frame) -> Void)?
    /// Called when the agent has started again and forgotten its commands.
    var onRestart: (@MainActor () -> Void)?

    /// FreeBSD drops input when its buffer is full, so only this many bytes
    /// may be on the way to the agent. The buffer holds 23040 bytes.
    private static let maxInFlight = 16384
    private var inFlight = 0
    private var queue: [Frame] = []

    private let toAgent = Pipe()
    private let fromAgent = Pipe()
    private let writer: DispatchIO
    private let source: any DispatchSourceRead
    private var decoder = FrameDecoder()

    init() {
        machineInput = toAgent.fileHandleForReading
        machineOutput = fromAgent.fileHandleForWriting
        writer = DispatchIO(
            type: .stream, fileDescriptor: toAgent.fileHandleForWriting.fileDescriptor,
            queue: .main, cleanupHandler: { _ in })
        source = DispatchSource.makeReadSource(
            fileDescriptor: fromAgent.fileHandleForReading.fileDescriptor, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.readAvailable() }
        }
        source.resume()
    }

    /// Pings every second until the agent answers. Pings sent before the agent
    /// has started are lost, so one is not enough.
    func waitUntilReady(timeout: Duration) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while !isReady, clock.now < deadline {
            write(Frame(kind: .ping))
            try? await Task.sleep(for: .seconds(1))
        }
        return isReady
    }

    /// Sends a frame, or queues it until the agent has read the earlier ones.
    func send(_ frame: Frame) {
        queue.append(frame)
        flush()
    }

    private func flush() {
        while let next = queue.first, inFlight == 0 || inFlight + next.size <= Self.maxInFlight {
            queue.removeFirst()
            inFlight += next.size
            write(next)
        }
    }

    private func write(_ frame: Frame) {
        let data = frame.encoded.withUnsafeBytes { DispatchData(bytes: $0) }
        writer.write(offset: 0, data: data, queue: .main) { _, _, _ in }
    }

    private func readAvailable() {
        var buffer = [UInt8](repeating: 0, count: 65536)
        let count = read(fromAgent.fileHandleForReading.fileDescriptor, &buffer, buffer.count)
        guard count > 0 else { return source.cancel() }
        for frame in decoder.push(buffer.prefix(count)) { handle(frame) }
    }

    private func handle(_ frame: Frame) {
        switch frame.kind {
        case .hello, .pong:
            guard frame.payload.first == Frame.version else {
                return log("the agent uses another protocol version; install it again")
            }
            if frame.kind == .hello, isReady {
                inFlight = 0
                queue.removeAll()
                onRestart?()
            }
            isReady = true
        case .received:
            inFlight = max(0, inFlight - frame.number)
            flush()
        default:
            onFrame?(frame)
        }
    }
}
