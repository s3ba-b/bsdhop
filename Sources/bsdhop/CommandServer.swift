import Foundation

/// Runs inside `bsdhop start`. Connects each `bsdhop <command>` with the agent.
@MainActor
final class CommandServer {
    private let agent: AgentClient
    private let listener: any DispatchSourceRead
    var isShuttingDown = false
    var isSuspending = false
    /// True if nobody asked for the shutdown, so a new command may start the machine again.
    var isUnused = false
    /// Describes the machine for `bsdhop status`.
    var describe: (@MainActor () async -> String)?
    /// Answers `bsdhop forward`.
    var forward: (@MainActor (String) throws(PortError) -> String)?
    /// Shuts FreeBSD down for `bsdhop stop`.
    var shutDown: (@MainActor () -> Void)?
    /// Suspends the machine for `bsdhop suspend`. Returns only if that is not possible.
    var suspend: (@MainActor () async -> String)?

    init(agent: AgentClient) throws {
        self.agent = agent
        let descriptor = try CommandSocket.listen()
        Background.clearLog()
        listener = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .main)
        listener.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.accept(from: descriptor) }
        }
        listener.resume()
    }

    private func accept(from listener: Int32) {
        let descriptor = Darwin.accept(listener, nil, nil)
        guard descriptor >= 0 else { return }
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout.size(ofValue: on)))
        CommandConnection(descriptor: descriptor, agent: agent, server: self).start()
    }
}

/// One `bsdhop <command>` in another terminal window.
@MainActor
private final class CommandConnection: AgentStream {
    private let channel: DispatchIO
    private let agent: AgentClient
    private let server: CommandServer
    private var decoder = FrameDecoder()
    private var id: UInt32?
    /// Frames that arrived while FreeBSD was still starting.
    private var waiting: [Frame]?
    private var isClosed = false

    init(descriptor: Int32, agent: AgentClient, server: CommandServer) {
        self.agent = agent
        self.server = server
        channel = DispatchIO(
            type: .stream, fileDescriptor: descriptor, queue: .main,
            cleanupHandler: { _ in close(descriptor) })
        channel.setLimit(lowWater: 1)
    }

    func start() {
        // The handler keeps this object alive until the client disconnects.
        channel.read(offset: 0, length: .max, queue: .main) { [self] done, data, _ in
            MainActor.assumeIsolated {
                if let data, !data.isEmpty {
                    for frame in decoder.push(data) { passToAgent(frame) }
                }
                if done { disconnected() }
            }
        }
    }

    /// Keeps the command until FreeBSD can run it.
    private func waitForAgent(_ first: Frame) {
        waiting = [first]
        Task { @MainActor in
            let isReady = await agent.waitUntilReady(timeout: .seconds(60))
            let frames = waiting ?? []
            waiting = nil
            guard !isClosed else { return }
            guard isReady else {
                return reply(.failed("the agent in FreeBSD does not answer; to install it again: bsdhop stop; bsdhop setup"))
            }
            for frame in frames { passToAgent(frame) }
        }
    }

    private func passToAgent(_ frame: Frame) {
        if waiting != nil, frame.kind != .exec, frame.kind != .terminal {
            // The client sends at most Frame.window bytes without credit.
            waiting?.append(frame)
            return
        }
        var frame = frame
        switch frame.kind {
        case .exec where id == nil, .terminal where id == nil:
            guard !server.isShuttingDown else {
                return reply(.failed("FreeBSD is shutting down; try again in a moment"))
            }
            guard !server.isSuspending else {
                return reply(.failed("the machine is being suspended; try again in a moment"))
            }
            guard agent.isReady else { return waitForAgent(frame) }
            let id = agent.open(self)
            self.id = id
            frame.id = id
            agent.send(frame)
        case .use:
            // The time starts again, so the command that follows is not too late.
            agent.markUse()
            reply(Frame(kind: .use, payload: [server.isUnused ? 0 : 1]))
        case .status:
            Task { @MainActor in
                reply(Frame(kind: .stdout, payload: Array((await server.describe?() ?? "").utf8)))
                reply(Frame(kind: .exit, payload: [0]))
            }
        case .forward:
            do throws(PortError) {
                let answer = try server.forward?(String(decoding: frame.payload, as: UTF8.self)) ?? ""
                reply(Frame(kind: .stdout, payload: Array(answer.utf8)))
                reply(Frame(kind: .exit, payload: [0]))
            } catch {
                reply(.failed(error.message, code: 1))
            }
        case .suspend:
            Task { @MainActor in
                // After success, the end of this process closes the connection.
                if let problem = await server.suspend?() { reply(.failed(problem, code: 1)) }
            }
        case .shutdown where server.isSuspending:
            reply(.failed("the machine is being suspended; try again in a moment", code: 1))
        case .shutdown:
            // The answer is the end of this process, which closes the connection.
            server.shutDown?()
        case .stdin, .signal, .credit, .resize:
            guard let id, agent.isOpen(id) else { return }
            frame.id = id
            agent.send(frame)
        default:
            break
        }
    }

    /// If the user closed the terminal or a pipe, the command gets SIGHUP.
    private func disconnected() {
        isClosed = true
        channel.close(flags: .stop)
        if let id { agent.cancel(id) }
    }

    func received(_ frame: Frame) { reply(frame) }

    func lost(_ reason: String) { reply(.failed(reason)) }

    private func reply(_ frame: Frame) {
        var frame = frame
        frame.id = 0
        let data = frame.encoded.withUnsafeBytes { DispatchData(bytes: $0) }
        channel.write(offset: 0, data: data, queue: .main) { _, _, _ in }
    }
}
