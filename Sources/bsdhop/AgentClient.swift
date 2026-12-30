import Foundation

/// A command or connection that receives frames from the agent.
@MainActor
protocol AgentStream: AnyObject {
    func received(_ frame: Frame)
    /// The agent has started again and lost this stream.
    func agentRestarted()
    /// False if the stream does not keep an unused machine running.
    var countsAsUse: Bool { get }
}

extension AgentStream {
    var countsAsUse: Bool { true }
}

/// Talks to the agent in FreeBSD over the second serial port.
@MainActor
final class AgentClient {
    /// The machine's ends of the port.
    let machineInput: FileHandle
    let machineOutput: FileHandle

    private(set) var isReady = false
    /// How many times the agent has started.
    private(set) var starts = 0
    private var hasReportedVersion = false
    private var streams: [UInt32: any AgentStream] = [:] {
        didSet {
            let count = streams.values.count(where: \.countsAsUse)
            if count != usedStreams { markUse() }
            usedStreams = count
        }
    }
    private var usedStreams = 0
    /// This clock does not run while the Mac sleeps.
    private var lastUse = SuspendingClock().now
    private var lastID: UInt32 = 0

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

    /// Registers a stream and returns its id. It is removed after `exit` or `failed`.
    func open(_ stream: any AgentStream) -> UInt32 {
        lastID &+= 1
        streams[lastID] = stream
        return lastID
    }

    /// How long there has been no command and no connection.
    var idleTime: Duration { usedStreams > 0 ? .zero : SuspendingClock().now - lastUse }

    func markUse() { lastUse = SuspendingClock().now }

    func isOpen(_ id: UInt32) -> Bool { streams[id] != nil }

    /// Tells the command or connection that nobody uses it any more.
    func cancel(_ id: UInt32) {
        guard streams.removeValue(forKey: id) != nil else { return }
        send(Frame(kind: .signal, id: id, payload: [UInt8(SIGHUP)]))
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
                // The agent answers every ping, but one message is enough.
                if !hasReportedVersion {
                    log("the agent uses another protocol version; run: bsdhop setup")
                }
                hasReportedVersion = true
                return
            }
            if frame.kind == .hello { starts += 1 }
            if frame.kind == .hello, isReady {
                inFlight = 0
                queue.removeAll()
                let lost = streams.values
                streams.removeAll()
                for stream in lost { stream.agentRestarted() }
            }
            isReady = true
        case .received:
            inFlight = max(0, inFlight - frame.number)
            flush()
        default:
            pass(frame)
        }
    }

    private func pass(_ frame: Frame) {
        guard let stream = streams[frame.id] else {
            // Nobody reads this output any more. Let the command write it and end.
            if frame.kind == .stdout || frame.kind == .stderr {
                send(.credit(frame.payload.count, id: frame.id))
            }
            return
        }
        if frame.kind == .exit || frame.kind == .failed {
            streams.removeValue(forKey: frame.id)
        }
        stream.received(frame)
    }
}
