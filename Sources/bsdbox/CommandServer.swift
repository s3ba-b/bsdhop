import Foundation

/// Runs inside `bsdbox start`. Connects each `bsdbox <command>` with the agent.
@MainActor
final class CommandServer {
    private final class Connection {
        let channel: DispatchIO
        var decoder = FrameDecoder()
        var isRunning = false

        init(channel: DispatchIO) { self.channel = channel }
    }

    private let agent: AgentClient
    private let listener: any DispatchSourceRead
    private var connections: [UInt32: Connection] = [:]
    private var lastID: UInt32 = 0

    init(agent: AgentClient) throws {
        self.agent = agent
        let descriptor = try CommandSocket.listen()
        listener = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .main)
        listener.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.accept(from: descriptor) }
        }
        listener.resume()
        agent.onFrame = { [weak self] in self?.passToClient($0) }
        agent.onRestart = { [weak self] in self?.agentRestarted() }
    }

    private func accept(from listener: Int32) {
        let descriptor = Darwin.accept(listener, nil, nil)
        guard descriptor >= 0 else { return }
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout.size(ofValue: on)))

        lastID &+= 1
        let id = lastID
        let channel = DispatchIO(
            type: .stream, fileDescriptor: descriptor, queue: .main,
            cleanupHandler: { _ in close(descriptor) })
        channel.setLimit(lowWater: 1)
        connections[id] = Connection(channel: channel)
        channel.read(offset: 0, length: .max, queue: .main) { [weak self] done, data, _ in
            MainActor.assumeIsolated {
                if let data, !data.isEmpty { self?.received(data, from: id) }
                if done { self?.disconnected(id) }
            }
        }
    }

    private func received(_ data: DispatchData, from id: UInt32) {
        guard let connection = connections[id] else { return }
        for var frame in connection.decoder.push(data) {
            frame.id = id
            switch frame.kind {
            case .exec where !connection.isRunning:
                guard agent.isReady else {
                    reply(.failed("FreeBSD is still starting; try again in a moment"), to: id)
                    continue
                }
                connection.isRunning = true
                agent.send(frame)
            case .stdin, .signal, .credit:
                if connection.isRunning { agent.send(frame) }
            default:
                break
            }
        }
    }

    private func disconnected(_ id: UInt32) {
        guard let connection = connections.removeValue(forKey: id) else { return }
        connection.channel.close(flags: .stop)
        // The user closed the terminal or a pipe: tell the command, as a terminal would.
        if connection.isRunning {
            agent.send(Frame(kind: .signal, id: id, payload: [UInt8(SIGHUP)]))
        }
    }

    private func passToClient(_ frame: Frame) {
        guard let connection = connections[frame.id] else {
            // Nobody reads this output any more. Let the command write it and end.
            if frame.kind == .stdout || frame.kind == .stderr {
                agent.send(.credit(frame.payload.count, id: frame.id))
            }
            return
        }
        if frame.kind == .exit || frame.kind == .failed { connection.isRunning = false }
        reply(frame, to: frame.id)
    }

    private func agentRestarted() {
        for (id, connection) in connections where connection.isRunning {
            connection.isRunning = false
            reply(.failed("the agent in FreeBSD restarted; the command was lost"), to: id)
        }
    }

    private func reply(_ frame: Frame, to id: UInt32) {
        var frame = frame
        frame.id = 0
        let data = frame.encoded.withUnsafeBytes { DispatchData(bytes: $0) }
        connections[id]?.channel.write(offset: 0, data: data, queue: .main) { _, _, _ in }
    }
}
