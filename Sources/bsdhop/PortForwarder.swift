import Foundation

/// A port on macOS and the port in FreeBSD that it leads to.
struct PortPair {
    /// Stands before a port that is open to the local network.
    private static let networkPrefix = "lan:"

    let mac: UInt16
    let bsd: UInt16
    /// True if other computers in the local network can connect.
    let isShared: Bool

    init(mac: UInt16, bsd: UInt16, isShared: Bool = false) {
        self.mac = mac
        self.bsd = bsd
        self.isShared = isShared
    }

    var text: String { "\(isShared ? Self.networkPrefix : "")\(mac):\(bsd)" }

    /// Reads "8080" or "8080:80", and the same after "lan:".
    init?(_ text: String) {
        isShared = text.hasPrefix(Self.networkPrefix)
        let parts = text.dropFirst(isShared ? Self.networkPrefix.count : 0).split(separator: ":", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count),
              let mac = UInt16(parts[0]), let bsd = UInt16(parts[parts.count - 1]),
              mac > 0, bsd > 0
        else { return nil }
        self.mac = mac
        self.bsd = bsd
    }
}

/// Accepts connections on localhost in macOS and passes them to FreeBSD.
/// Other computers cannot connect, unless the port is shared.
@MainActor
final class PortForwarder {
    private let agent: AgentClient
    /// The port in FreeBSD may change; new connections then go to the new one.
    private(set) var ports: PortPair
    private var listeners: [any DispatchSourceRead] = []
    private var hasReportedFailure = false

    init(agent: AgentClient, ports: PortPair) throws {
        self.agent = agent
        self.ports = ports
        do {
            // Also for a shared port, because this finds out whether another
            // program on this Mac uses it.
            try listen(onAllAddresses: false)
            if ports.isShared { try listen(onAllAddresses: true) }
        } catch {
            stop()
            throw error
        }
    }

    private func listen(onAllAddresses isShared: Bool) throws {
        var descriptors: [Int32] = []
        do {
            // Programs try both addresses of localhost, in either order.
            for family in [AF_INET, AF_INET6] {
                descriptors.append(try Self.listen(family, port: ports.mac, onAllAddresses: isShared))
            }
        } catch {
            // A half of the change would leave the port open.
            for descriptor in descriptors { close(descriptor) }
            throw error
        }
        for descriptor in descriptors {
            let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.accept(from: descriptor) }
            }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            listeners.append(source)
        }
    }

    /// Changes a port that was open only to this Mac.
    func change(to new: PortPair) throws {
        if new.isShared { try listen(onAllAddresses: true) }
        ports = new
    }

    /// Accepts no new connections. The open ones go on.
    func stop() {
        for source in listeners { source.cancel() }
        listeners = []
    }

    private static func listen(_ family: Int32, port: UInt16, onAllAddresses isShared: Bool) throws -> Int32 {
        let descriptor = socket(family, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw CommandSocket.currentError() }
        // Allows starting again while old connections are still closing.
        set(SO_REUSEADDR, on: descriptor, level: SOL_SOCKET)

        let result: Int32
        if family == AF_INET {
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = port.bigEndian
            address.sin_addr.s_addr = (isShared ? INADDR_ANY : INADDR_LOOPBACK).bigEndian
            result = bind(descriptor, to: &address)
        } else {
            var address = sockaddr_in6()
            address.sin6_family = sa_family_t(AF_INET6)
            address.sin6_port = port.bigEndian
            address.sin6_addr = isShared ? in6addr_any : in6addr_loopback
            // IPv4 has a socket of its own.
            set(IPV6_V6ONLY, on: descriptor, level: IPPROTO_IPV6)
            result = bind(descriptor, to: &address)
        }
        guard result == 0, Darwin.listen(descriptor, 128) == 0 else {
            let error = CommandSocket.currentError()
            close(descriptor)
            throw error
        }
        return descriptor
    }

    private static func bind<Address>(_ descriptor: Int32, to address: inout Address) -> Int32 {
        let size = socklen_t(MemoryLayout<Address>.size)
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(descriptor, $0, size) }
        }
    }

    private static func set(_ option: Int32, on descriptor: Int32, level: Int32) {
        var on: Int32 = 1
        setsockopt(descriptor, level, option, &on, socklen_t(MemoryLayout.size(ofValue: on)))
    }

    private func accept(from listener: Int32) {
        var peer = sockaddr_storage()
        var size = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let descriptor = withUnsafeMutablePointer(to: &peer) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.accept(listener, $0, &size) }
        }
        guard descriptor >= 0 else { return }
        // A shared port is open on all addresses of the Mac, also on those that
        // can be reached from the internet or a VPN.
        guard LocalNetwork.contains(peer) else {
            close(descriptor)
            return
        }
        Self.set(SO_NOSIGPIPE, on: descriptor, level: SOL_SOCKET)
        Self.set(TCP_NODELAY, on: descriptor, level: IPPROTO_TCP)

        let connection = ForwardedConnection(descriptor: descriptor, agent: agent)
        guard agent.isReady else { return connection.abort() }
        connection.start(port: ports.bsd) { [weak self] message in self?.report(message) }
    }

    /// Reports only the first failure, because browsers try again many times.
    private func report(_ message: String) {
        guard !hasReportedFailure else { return }
        hasReportedFailure = true
        log("port \(ports.mac): cannot reach port \(ports.bsd) in FreeBSD: \(message)")
    }
}

/// One TCP connection. See "Connections" in docs/protocol.md.
@MainActor
private final class ForwardedConnection: AgentStream {
    private static let chunk = 4096

    private let descriptor: Int32
    private let channel: DispatchIO
    private let agent: AgentClient
    private var id: UInt32 = 0
    /// How many bytes from the client the agent still accepts.
    private var credit = Frame.window
    private var isReading = false
    private var inputEnded = false
    private var waitingWrites = 0
    private var outputEnded = false
    private var onFailure: (@MainActor (String) -> Void)?

    init(descriptor: Int32, agent: AgentClient) {
        self.descriptor = descriptor
        self.agent = agent
        channel = DispatchIO(
            type: .stream, fileDescriptor: descriptor, queue: .main,
            cleanupHandler: { _ in close(descriptor) })
        channel.setLimit(lowWater: 1)
    }

    func start(port: UInt16, onFailure: @escaping @MainActor (String) -> Void) {
        self.onFailure = onFailure
        id = agent.open(self)
        agent.send(Frame(kind: .connect, id: id, payload: [UInt8(port >> 8), UInt8(port & 0xff)]))
        readMore()
    }

    /// Closes the connection so that the client sees an error, not an empty answer.
    func abort() {
        var option = linger(l_onoff: 1, l_linger: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_LINGER, &option, socklen_t(MemoryLayout<linger>.size))
        channel.close(flags: .stop)
    }

    func received(_ frame: Frame) {
        switch frame.kind {
        case .stdout where frame.payload.isEmpty:
            // The server sends nothing more. The client may still send.
            outputEnded = true
            endOutput()
        case .stdout:
            write(frame.payload)
        case .credit:
            credit += frame.number
            readMore()
        case .exit:
            // Finishes the writes that are still waiting.
            channel.close()
        case .failed:
            onFailure?(String(decoding: frame.payload.dropFirst(), as: UTF8.self))
            abort()
        default:
            break
        }
    }

    func lost(_ reason: String) { abort() }

    /// Reads from the client, but never more than the agent accepts.
    private func readMore() {
        guard !isReading, !inputEnded, credit > 0 else { return }
        isReading = true
        let wanted = min(Self.chunk, credit)
        var count = 0
        channel.read(offset: 0, length: wanted, queue: .main) { [self] done, data, error in
            MainActor.assumeIsolated {
                if let data, !data.isEmpty {
                    count += data.count
                    credit -= data.count
                    agent.send(Frame(kind: .stdin, id: id, payload: Array(data)))
                }
                guard done else { return }
                isReading = false
                if error != 0 {
                    cancel()
                } else if count < wanted {
                    inputEnded = true
                    agent.send(Frame(kind: .stdin, id: id))
                } else {
                    readMore()
                }
            }
        }
    }

    /// Tells the client that the server has finished, after the last write. A
    /// barrier of DispatchIO would also wait until the client sends something.
    private func endOutput() {
        guard outputEnded, waitingWrites == 0 else { return }
        shutdown(descriptor, SHUT_WR)
    }

    private func write(_ bytes: [UInt8]) {
        waitingWrites += 1
        let data = bytes.withUnsafeBytes { DispatchData(bytes: $0) }
        channel.write(offset: 0, data: data, queue: .main) { [self] done, _, error in
            MainActor.assumeIsolated {
                guard done else { return }
                waitingWrites -= 1
                if error == 0 {
                    endOutput()
                    agent.send(.credit(bytes.count, id: id))
                } else {
                    cancel()
                }
            }
        }
    }

    /// The client is gone.
    private func cancel() {
        inputEnded = true
        guard agent.isOpen(id) else { return }
        agent.cancel(id)
        channel.close(flags: .stop)
    }
}
