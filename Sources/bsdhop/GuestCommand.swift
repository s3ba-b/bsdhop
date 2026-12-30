import Foundation

/// A command that bsdhop itself runs in FreeBSD, with a short output.
@MainActor
final class GuestCommand: AgentStream {
    let countsAsUse = false
    private let agent: AgentClient
    private var id: UInt32 = 0
    private var text = ""
    private var code: UInt8?

    private init(agent: AgentClient) { self.agent = agent }

    /// Returns nil after success, or what went wrong.
    static func run(_ words: [String], with agent: AgentClient, timeout: Duration) async -> String? {
        let command = GuestCommand(agent: agent)
        command.id = agent.open(command)
        agent.send(Frame(kind: .exec, id: command.id, payload: words.flatMap { Array($0.utf8) + [0] }))
        agent.send(Frame(kind: .stdin, id: command.id))
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while command.code == nil, clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard let code = command.code else {
            agent.cancel(command.id)
            return "FreeBSD did not answer in time"
        }
        let text = command.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return code == 0 ? nil : text.isEmpty ? "exit code \(code)" : text
    }

    func received(_ frame: Frame) {
        switch frame.kind {
        case .stdout, .stderr:
            agent.send(.credit(frame.payload.count, id: id))
            text += String(decoding: frame.payload, as: UTF8.self)
        case .failed:
            text += String(decoding: frame.payload.dropFirst(), as: UTF8.self)
            code = frame.payload.first ?? 255
        case .exit:
            code = frame.payload.first ?? 255
        default:
            break
        }
    }

    func lost(_ reason: String) {
        text = reason
        code = 255
    }
}
