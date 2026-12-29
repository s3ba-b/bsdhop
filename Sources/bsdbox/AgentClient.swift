import Foundation

/// Talks to the agent in FreeBSD over the second serial port.
///
/// The protocol is described in agent/src/main.rs.
@MainActor
final class AgentClient {
    /// The machine's ends of the port.
    let machineInput: FileHandle
    let machineOutput: FileHandle

    private let toAgent = Pipe()
    private let fromAgent = Pipe()
    private let source: any DispatchSourceRead
    private var received: [UInt8] = []
    private var timer: Timer?
    private var onPong: (@MainActor () -> Void)?

    init() {
        machineInput = toAgent.fileHandleForReading
        machineOutput = fromAgent.fileHandleForWriting
        source = DispatchSource.makeReadSource(
            fileDescriptor: fromAgent.fileHandleForReading.fileDescriptor, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.readAvailable() }
        }
        source.resume()
    }

    /// Sends `ping` every second until the agent answers.
    /// Pings sent before the agent has started are lost, so one is not enough.
    func waitForPong(timeout: TimeInterval, completion: @escaping @MainActor (Bool) -> Void) {
        let deadline = Date(timeIntervalSinceNow: timeout)
        onPong = { [weak self] in
            self?.finishWaiting()
            completion(true)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if Date() > deadline {
                    self.finishWaiting()
                    completion(false)
                } else {
                    self.toAgent.fileHandleForWriting.write(Data("ping\n".utf8))
                }
            }
        }
    }

    /// Asks the agent to shut FreeBSD down.
    func sendShutdown() {
        toAgent.fileHandleForWriting.write(Data("shutdown\n".utf8))
    }

    private func finishWaiting() {
        timer?.invalidate()
        timer = nil
        onPong = nil
    }

    private func readAvailable() {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let count = read(fromAgent.fileHandleForReading.fileDescriptor, &buffer, buffer.count)
        guard count > 0 else { return source.cancel() }
        received += buffer.prefix(count)
        while let end = received.firstIndex(of: UInt8(ascii: "\n")) {
            let line = received[..<end]
            if line.elementsEqual("pong".utf8) { onPong?() }
            received.removeSubrange(...end)
        }
    }
}
