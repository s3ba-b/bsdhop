import Foundation

/// The ports of macOS that lead to FreeBSD. They can change while the machine runs.
@MainActor
final class PortManager {
    /// Stands for the servers that FreeBSD finds by itself.
    static let automaticWord = "auto"

    private let agent: AgentClient
    private var chosen: [UInt16: PortForwarder] = [:]
    private var found: [UInt16: PortForwarder] = [:]
    /// Servers whose port cannot be opened on macOS, with the reason.
    private var unavailable: [UInt16: String] = [:]
    /// The last list from the watcher.
    private var servers: Set<UInt16> = []
    private var watcher: PortWatcher?

    init(agent: AgentClient) { self.agent = agent }

    var isAutomatic: Bool { watcher != nil }

    /// The values of `--forward` that give the same ports after the next start.
    var settings: [String] {
        chosen.values.map(\.ports).sorted { $0.mac < $1.mac }.map(\.text)
            + (isAutomatic ? [Self.automaticWord] : [])
    }

    func add(_ ports: PortPair) throws {
        if chosen[ports.mac] != nil { throw POSIXError(.EADDRINUSE) }
        // The user's choice is more important than what was found.
        if let forwarder = found[ports.mac] {
            try forwarder.change(to: ports)
            found.removeValue(forKey: ports.mac)
            chosen[ports.mac] = forwarder
        } else {
            chosen[ports.mac] = try PortForwarder(agent: agent, ports: ports)
        }
        update(servers)
    }

    /// Returns false if the port was not forwarded. Open connections stay open.
    func remove(_ port: UInt16) -> Bool {
        guard let forwarder = chosen.removeValue(forKey: port) else { return false }
        forwarder.stop()
        // The system closes the port a moment later.
        Task { @MainActor in update(servers) }
        return true
    }

    func setAutomatic(_ isOn: Bool) {
        guard isOn != isAutomatic else { return }
        watcher?.stop()
        watcher = isOn ? PortWatcher(agent: agent) { [weak self] in self?.update($0) } : nil
        if !isOn { update([]) }
    }

    /// Follows the servers in FreeBSD: opens the ports of new ones, and closes
    /// the ports of those that have ended.
    private func update(_ servers: Set<UInt16>) {
        self.servers = servers
        let reachable = Set(chosen.values.map(\.ports.bsd))
        let wanted = servers.subtracting(reachable).subtracting(chosen.keys)
        for port in found.keys where !wanted.contains(port) {
            found.removeValue(forKey: port)?.stop()
        }
        unavailable = [:]
        for port in wanted where found[port] == nil {
            do {
                found[port] = try PortForwarder(agent: agent, ports: PortPair(mac: port, bsd: port))
            } catch {
                unavailable[port] = Self.reason(error)
            }
        }
    }

    static func reason(_ error: any Error) -> String {
        guard let error = error as? POSIXError else { return error.localizedDescription }
        return String(cString: strerror(error.code.rawValue))
    }

    /// Lines for `bsdhop status` and `bsdhop forward`.
    var description: [String] {
        let all = chosen.values.map { ($0.ports, "") } + found.values.map { ($0.ports, " (found)") }
        return all.sorted { $0.0.mac < $1.0.mac }.map { ports, note in
            "localhost:\(ports.mac) \(ports.isShared ? "(also from the local network) " : "")leads to port \(ports.bsd) in FreeBSD\(note)"
        } + unavailable.sorted { $0.key < $1.key }.map { port, reason in
            "port \(port) in FreeBSD has a server, but cannot be opened on macOS: \(reason)"
        } + (isAutomatic ? ["new servers in FreeBSD are found by themselves"] : [])
    }

    /// Answers `bsdhop forward`. Throws a message for the user.
    func perform(_ request: String) throws(PortError) -> String {
        let words = request.split(separator: " ").map(String.init)
        switch (words.first, words.dropFirst().first) {
        case ("add", Self.automaticWord):
            setAutomatic(true)
        case ("remove", Self.automaticWord):
            guard isAutomatic else { throw PortError("ports are not found by themselves now") }
            setAutomatic(false)
        case ("add", let value?):
            guard let ports = PortPair(value) else { throw PortError("\(value) is not a port") }
            do {
                try add(ports)
            } catch {
                throw PortError("cannot use port \(ports.mac) on macOS: \(Self.reason(error))")
            }
        case ("remove", let value?):
            guard let port = UInt16(value) else { throw PortError("\(value) is not a port") }
            guard remove(port) else { throw PortError("port \(port) was not added with --forward or forward") }
        default:
            break
        }
        let lines = description
        return lines.isEmpty ? "no ports are forwarded\n" : lines.joined(separator: "\n") + "\n"
    }
}

struct PortError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

/// Runs a program in FreeBSD that reports which TCP ports have a server.
@MainActor
private final class PortWatcher: AgentStream {
    private static let command = ["/usr/local/libexec/bsdhop-system", "watch-ports"]
    /// More servers than this are not expected, and would only use up descriptors.
    private static let maxPorts = 200

    let countsAsUse = false

    private let agent: AgentClient
    private let report: (Set<UInt16>) -> Void
    private var id: UInt32?
    private var isStopped = false
    private var text = ""

    init(agent: AgentClient, report: @escaping (Set<UInt16>) -> Void) {
        self.agent = agent
        self.report = report
        start()
    }

    func stop() {
        isStopped = true
        if let id { agent.cancel(id) }
    }

    private func start() {
        Task { @MainActor in
            while !agent.isReady {
                try? await Task.sleep(for: .seconds(1))
                if isStopped { return }
            }
            guard !isStopped else { return }
            text = ""
            let id = agent.open(self)
            self.id = id
            agent.send(Frame(kind: .exec, id: id, payload: Self.command.flatMap { Array($0.utf8) + [0] }))
        }
    }

    func received(_ frame: Frame) {
        guard !isStopped, let id else { return }
        switch frame.kind {
        case .stdout:
            agent.send(.credit(frame.payload.count, id: id))
            text += String(decoding: frame.payload, as: UTF8.self)
            // Each line is a complete list.
            var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            text = String(lines.removeLast().suffix(4096))
            if let last = lines.last {
                report(Set(last.split(separator: " ").compactMap { UInt16($0) }.prefix(Self.maxPorts)))
            }
        case .stderr:
            agent.send(.credit(frame.payload.count, id: id))
        case .exit, .failed:
            restart()
        default:
            break
        }
    }

    func lost(_ reason: String) { restart() }

    private func restart() {
        id = nil
        report([])
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            if !isStopped { start() }
        }
    }
}
