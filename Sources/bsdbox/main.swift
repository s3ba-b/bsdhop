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

let usage = """
    usage: bsdbox start [--share <directory>] [--forward <port>[:<port>]]... <disk-image.raw>
               start FreeBSD in this terminal window
               --share    show a macOS directory in FreeBSD as /mnt/mac
               --forward  pass connections from a port on macOS to a port in FreeBSD
           bsdbox [--] <command> [argument ...]
               run a command in the started FreeBSD
           bsdbox --ping <disk-image.raw>
               check that the agent answers
    """

func failWithUsage() -> Never {
    FileHandle.standardError.write(Data((usage + "\n").utf8))
    exit(2)
}

var arguments = Array(CommandLine.arguments.dropFirst())
guard !arguments.isEmpty else { failWithUsage() }
var share: URL?
var forwardedPorts: [PortPair] = []
var pingOnly = false
switch arguments.first {
case "-h", "--help":
    print(usage)
    exit(0)
case "start":
    while arguments.count > 3, arguments[1].hasPrefix("--") {
        let value = arguments[2]
        switch arguments[1] {
        case "--share":
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: value, isDirectory: &isDirectory),
                  isDirectory.boolValue
            else {
                log("there is no directory \(value)")
                exit(1)
            }
            share = URL(fileURLWithPath: value, isDirectory: true)
        case "--forward":
            guard let pair = PortPair(value) else {
                log("--forward needs a port, such as 8080, or two, such as 8080:80")
                exit(2)
            }
            forwardedPorts.append(pair)
        default:
            failWithUsage()
        }
        arguments.removeSubrange(1...2)
    }
case "--ping":
    pingOnly = true
case "--" where arguments.count > 1:
    CommandClient.run(Array(arguments.dropFirst()))
case let word? where !word.hasPrefix("-"):
    CommandClient.run(arguments)
default:
    failWithUsage()
}
guard arguments.count == 2, !arguments[1].hasPrefix("-") else { failWithUsage() }
let image = URL(fileURLWithPath: arguments[1])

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
        image: image,
        share: share,
        console: (keyboard.fileHandleForReading, consoleOutput),
        agent: (agent.machineInput, agent.machineOutput)
    ))
} catch {
    log("cannot configure the machine: \(error)")
    exit(1)
}

var server: CommandServer?
var forwarders: [PortForwarder] = []
if !pingOnly {
    if let other = CommandSocket.connect() {
        close(other)
        log("a machine is already running in another terminal window")
        exit(1)
    }
    do {
        server = try CommandServer(agent: agent)
    } catch {
        log("cannot open the socket for commands: \(error)")
        exit(1)
    }
    for ports in forwardedPorts {
        do {
            forwarders.append(try PortForwarder(agent: agent, ports: ports))
        } catch {
            log("cannot use port \(ports.mac) on macOS: \(error.localizedDescription)")
            exit(1)
        }
    }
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
    agent.send(Frame(kind: .shutdown))
    Task { @MainActor in
        try? await Task.sleep(for: .seconds(30))
        log("the machine did not shut down in time; stopping it")
        stopMachine()
    }
}

/// Boots, waits for the agent's answer, prints it and shuts down.
@MainActor
func ping() async {
    let started = Date()
    log("machine started; waiting for the agent")
    guard await agent.waitUntilReady(timeout: .seconds(60)) else {
        log("the agent did not answer in 60 s; stopping the machine")
        exitCode = 1
        return stopMachine()
    }
    print("pong")
    log(String(format: "the agent answered after %.1f s", Date().timeIntervalSince(started)))
    shutDownMachine()
}

/// Connects the terminal with the FreeBSD console and accepts commands.
@MainActor
func start() async {
    log("machine started; press Ctrl-] to stop it")
    Terminal.enterRawMode()
    input.resume()
    if await agent.waitUntilReady(timeout: .seconds(60)) {
        log("ready for commands from another terminal window, for example: bsdbox ls /")
    } else {
        log("the agent does not answer, so commands will not work; see README.md")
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
        Task { @MainActor in
            if pingOnly { await ping() } else { await start() }
        }
    }
}

RunLoop.main.run()
