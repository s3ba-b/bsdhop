import Foundation
import Virtualization

/// Ctrl-] stops the machine, as in telnet.
let escapeByte: UInt8 = 0x1d

@MainActor
func log(_ message: String) {
    FileHandle.standardError.write(Data("bsdbox: \(message)\r\n".utf8))
}

@MainActor
func finish(_ code: Int32) -> Never {
    Terminal.restore()
    exit(code)
}

@MainActor
final class MachineDelegate: NSObject, @MainActor VZVirtualMachineDelegate {
    func guestDidStop(_ virtualMachine: VZVirtualMachine) {
        log("the machine has shut down")
        finish(exitCode)
    }

    func virtualMachine(_ virtualMachine: VZVirtualMachine, didStopWithError error: any Error) {
        log("the machine stopped with an error: \(error)")
        finish(1)
    }
}

var arguments = Array(CommandLine.arguments.dropFirst())
let pingOnly = arguments.first == "--ping"
if pingOnly { arguments.removeFirst() }
guard arguments.count == 1, !arguments[0].hasPrefix("-") else {
    log("usage: bsdbox [--ping] <disk-image.raw>")
    exit(2)
}

/// The exit code to use when FreeBSD shuts down.
var exitCode: Int32 = 0

let keyboard = Pipe()
// FileHandle.nullDevice has no file descriptor, and the framework rejects it.
let consoleOutput = pingOnly
    ? FileHandle(forWritingAtPath: "/dev/null")!
    : FileHandle.standardOutput
let agent = AgentClient()
let machine: VZVirtualMachine
do {
    machine = VZVirtualMachine(configuration: try makeConfiguration(
        image: URL(fileURLWithPath: arguments[0]),
        console: (keyboard.fileHandleForReading, consoleOutput),
        agent: (agent.machineInput, agent.machineOutput)
    ))
} catch {
    log("cannot configure the machine: \(error)")
    exit(1)
}

let delegate = MachineDelegate()
machine.delegate = delegate

@MainActor
func stopMachine() {
    guard machine.canStop else { finish(1) }
    machine.stop { error in
        MainActor.assumeIsolated {
            if let error { log("cannot stop the machine: \(error)") }
            finish(error == nil ? exitCode : 1)
        }
    }
}

/// Asks the agent to shut FreeBSD down, and stops the machine by force if that
/// takes more than 30 seconds. `VZVirtualMachine.requestStop()` is not used,
/// because FreeBSD did not react to it (see stage 2 in docs/plan.md).
@MainActor
func shutDownMachine() {
    agent.sendShutdown()
    Task { @MainActor in
        try? await Task.sleep(for: .seconds(30))
        log("the machine did not shut down in time; stopping it")
        stopMachine()
    }
}

/// Boots, waits for the agent's answer, prints it and shuts down.
@MainActor
func ping() {
    let started = Date()
    log("machine started; waiting for the agent")
    agent.waitForPong(timeout: 60) { answered in
        if answered {
            print("pong")
            log(String(format: "the agent answered after %.1f s", Date().timeIntervalSince(started)))
        } else {
            log("the agent did not answer in 60 s; stopping the machine")
            exitCode = 1
            return stopMachine()
        }
        shutDownMachine()
    }
}

let input = DispatchSource.makeReadSource(fileDescriptor: STDIN_FILENO, queue: .main)
input.setEventHandler {
    MainActor.assumeIsolated {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let count = read(STDIN_FILENO, &buffer, buffer.count)
        guard count > 0 else { return input.cancel() }
        let bytes = buffer.prefix(count)
        if bytes.contains(escapeByte) { return stopMachine() }
        keyboard.fileHandleForWriting.write(Data(bytes))
    }
}

signal(SIGTERM, SIG_IGN)
let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
termination.setEventHandler { MainActor.assumeIsolated { stopMachine() } }
termination.resume()

machine.start { result in
    MainActor.assumeIsolated {
        if case .failure(let error) = result {
            log("cannot start the machine: \(error)")
            finish(1)
        }
        if pingOnly { return ping() }
        log("machine started; press Ctrl-] to stop it")
        Terminal.enterRawMode()
        input.resume()
    }
}

RunLoop.main.run()
