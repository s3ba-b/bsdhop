import Foundation
import Virtualization

/// Ctrl-] stops the machine, as in telnet.
let escapeByte: UInt8 = 0x1d

@MainActor
func log(_ message: String) {
    let line = "bsdhop: \(message)\r\n"
    Background.write(line, to: STDERR_FILENO)
    Background.report(line)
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

let version = "0.5.0"

let usage = """
    usage: bsdhop setup [--directory <directory>]
               download and prepare FreeBSD, or update the files in it
           bsdhop update [--yes]
               update bsdhop and the files in FreeBSD; makes a snapshot first
           bsdhop uninstall [--all] [--yes]
               delete the program; with --all, also FreeBSD with all systems
           bsdhop
               open a shell in the default system
           bsdhop [--] <command> [argument ...]
               run a command in the default system
           bsdhop [-d <name>] [-u <user>] [<command> [argument ...]]
               the same in another system or as another user, such as root

    Systems:
           bsdhop import [--setup <script>] <name> [<base.txz>]
               create a system from an archive, or download FreeBSD 15.2 for it;
               the first system becomes the default
               --setup    then run a script from macOS in it as root
           bsdhop export <name> <file.tzst>
               save a stopped system in a file, which import accepts
           bsdhop clone <name> <new name>
               copy a stopped system
           bsdhop copy [-u <user>] <from> <to>
               copy a file or directory between macOS and a system; a place in
               a system is <name>:<path>, or :<path> in the default one
           bsdhop list
               show the systems
           bsdhop set-default <name>
               choose the default system
           bsdhop set-user <name> <user>
               choose the user for commands in this system; creates a new one
           bsdhop stop <name>
               stop the programs of this system
           bsdhop remove [--yes] <name>
               delete this system with all its files

    Commands of a system as commands of macOS:
           bsdhop alias <name> [-d <name>] [-u <user>] [<command> [argument ...]]
               create the macOS command <name>, which runs this command in
               FreeBSD; without a command, the one with the same name
           bsdhop alias [--remove <name>]
               show the aliases, or delete one

    The machine that runs the systems. It starts when a command needs it:
           bsdhop start [option ...] [<disk-image.raw>]
               start it in the background; without an image, as the last time
               --share <directory>
                          show a macOS directory in FreeBSD as /mnt/mac; can be
                          repeated, and then each one is /mnt/mac/<its name>
               --forward <port> or <macOS port>:<FreeBSD port>
                          pass connections from a port on macOS to a port in
                          FreeBSD; can be repeated. With the word auto, do this
                          for every server that starts in FreeBSD.
                          lan:<port> also lets in other computers from the
                          local network
               --cpus <number>
                          processors of the machine; 2 if not given
               --memory <size>
                          memory of the machine, such as 4G or 512M; 2G if not
                          given
               --stop-after <time>
                          stop the machine after this time without commands and
                          connections, such as 30m or 2h; never if not given
               --console  stay in this terminal window and show the console
           bsdhop forward [[lan:]<port> or [lan:]<macOS port>:<FreeBSD port> or auto]
           bsdhop forward --remove <macOS port> or auto
               add or remove a port without a restart, or show the ports
           bsdhop status
               show the version, the disk image and whether the machine is
               running; the exit code is 1 if it is not
           bsdhop stop
               shut it down
           bsdhop grow <size>
               make its disk larger, for example to 20G; stop the machine first
           bsdhop snapshot create <name>
           bsdhop snapshot list
           bsdhop snapshot restore [--yes] <name>
           bsdhop snapshot remove [--yes] <name>
               save the whole machine with all its systems, and go back to it;
               stop the machine first
           bsdhop --system [<command> [argument ...]]
               open a shell or run a command in the machine itself, for repairs
           bsdhop --ping <disk-image.raw>
               check that the agent answers
           bsdhop help
           bsdhop --version
    """

func failWithUsage() -> Never {
    FileHandle.standardError.write(Data((usage + "\n").utf8))
    exit(2)
}

var arguments = Array(CommandLine.arguments.dropFirst())
var shares = Shares()
var forwardedPorts: [PortPair] = []
var findsPorts = false
var resources = Resources()
var idleLimit: IdleLimit?
var pingOnly = false
var inBackground = false
var withConsole = false
var installsAgent = false
var imagePath: String?
switch arguments.first {
case nil, "-d", "-u":
    var (name, user) = (Systems.defaultName, "")
    while let option = arguments.first, ["-d", "-u"].contains(option) {
        guard arguments.count > 1, !arguments[1].isEmpty else { failWithUsage() }
        if option == "-d" { name = arguments[1] } else { user = arguments[1] }
        arguments.removeFirst(2)
    }
    if arguments.first == "--" {
        arguments.removeFirst()
        if arguments.isEmpty { failWithUsage() }
    }
    if arguments.isEmpty { Systems.openShell(name: name, user: user) }
    Systems.run(arguments, name: name, user: user)
case "-h", "--help", arguments.count == 1 ? "help" : nil:
    print(usage)
    exit(0)
case "--version" where arguments.count == 1:
    print("bsdhop \(version)")
    exit(0)
case "setup" where arguments.count == 1:
    Setup.run(directory: nil)
case "setup" where arguments.count == 3 && arguments[1] == "--directory":
    Setup.run(directory: arguments[2])
case "update" where arguments.count == 1:
    Update.run(isConfirmed: false)
case "update" where arguments.count == 2 && arguments[1] == "--yes":
    Update.run(isConfirmed: true)
case "alias":
    Aliases.run(Array(arguments.dropFirst()))
case "uninstall":
    Uninstall.run(Array(arguments.dropFirst()))
case "start":
    let isPlain = arguments.count == 1
    while arguments.count > 1, arguments[1].hasPrefix("--") {
        if arguments[1] == "--console" || arguments[1] == Background.option {
            if arguments[1] == "--console" { withConsole = true } else { inBackground = true }
            arguments.remove(at: 1)
            continue
        }
        if inBackground, arguments[1] == Background.installOption {
            installsAgent = true
            arguments.remove(at: 1)
            continue
        }
        guard arguments.count > 2 else { failWithUsage() }
        let value = arguments[2]
        switch arguments[1] {
        case "--share":
            if let problem = shares.add(value) {
                log(problem)
                exit(1)
            }
        case "--forward" where value == PortManager.automaticWord:
            findsPorts = true
        case "--forward":
            guard let pair = PortPair(value) else {
                log("--forward needs a port, such as 8080, or two, such as 8080:80; lan: before them opens it to the local network")
                exit(2)
            }
            forwardedPorts.append(pair)
        case "--cpus":
            guard let number = Int(value) else {
                log("--cpus needs a number, such as 4")
                exit(2)
            }
            resources.cpus = number
        case "--memory":
            guard let size = ByteSize(value) else {
                log("--memory needs a size, such as 4G or 512M")
                exit(2)
            }
            resources.memory = size
        case "--stop-after":
            guard let limit = IdleLimit(value) else {
                log("--stop-after needs a time from 1m to 168h, such as 30m or 2h")
                exit(2)
            }
            idleLimit = limit
        default:
            failWithUsage()
        }
        arguments.removeSubrange(1...2)
    }
    guard arguments.count <= 2, arguments.count == 1 || !arguments[1].hasPrefix("-") else {
        failWithUsage()
    }
    if arguments.count == 2 {
        imagePath = arguments[1]
    } else if let last = Settings.load() {
        imagePath = last.image
        if isPlain {
            shares = Shares(last.sharedDirectories)
            forwardedPorts = last.forward.compactMap(PortPair.init)
            findsPorts = last.forward.contains(PortManager.automaticWord)
            idleLimit = last.stopAfter.flatMap(IdleLimit.init)
            resources.cpus = last.cpus ?? resources.cpus
            resources.memory = last.memory.flatMap(ByteSize.init) ?? resources.memory
        }
    } else {
        log("name the disk image: bsdhop start <disk-image.raw>")
        exit(2)
    }
    if inBackground { Background.beginReporting() }
    if let problem = resources.problem {
        log(problem)
        exit(2)
    }
    if inBackground {
        // Goes on below, as the machine.
    } else if !withConsole {
        let isReady = Background.launch(currentSettings()) {
            FileHandle.standardError.write(Data($0.utf8))
        }
        exit(isReady ? 0 : 1)
    }
case "status" where arguments.count == 1:
    CommandClient.ask(.status)
case "forward" where arguments.count == 1:
    CommandClient.ask(.forward)
case "forward" where arguments.count == 2 && !arguments[1].hasPrefix("-"):
    CommandClient.ask(.forward, "add \(arguments[1])")
case "forward" where arguments.count == 3 && arguments[1] == "--remove":
    CommandClient.ask(.forward, "remove \(arguments[2])")
case "stop" where arguments.count == 1:
    CommandClient.ask(.shutdown)
case "import" where arguments.count == 2 && !arguments[1].hasPrefix("-"):
    Systems.importDownload(name: arguments[1])
case "import" where arguments.count == 4 && arguments[1] == "--setup":
    Systems.importDownload(name: arguments[3], setup: arguments[2])
case "import" where arguments.count == 3 && arguments[1] != "--setup":
    Systems.importArchive(arguments[2], name: arguments[1])
case "import" where arguments.count == 5 && arguments[1] == "--setup":
    Systems.importArchive(arguments[4], name: arguments[3], setup: arguments[2])
case "export" where arguments.count == 3:
    Systems.export(arguments[1], to: arguments[2])
case "grow" where arguments.count == 2:
    guard let size = ByteSize(arguments[1]) else {
        log("grow needs a size, such as 20G")
        exit(2)
    }
    DiskImage.grow(to: size)
case "copy" where arguments.count == 3:
    Copy.run(from: arguments[1], to: arguments[2], user: "")
case "copy" where arguments.count == 5 && arguments[1] == "-u":
    Copy.run(from: arguments[3], to: arguments[4], user: arguments[2])
case "snapshot":
    Snapshots.run(Array(arguments.dropFirst()))
case "clone" where arguments.count == 3:
    Systems.call(["clone", arguments[1], arguments[2]])
case "list" where arguments.count == 1:
    Systems.call(["list"])
case "set-default" where arguments.count == 2:
    Systems.call(["set-default", arguments[1]])
case "set-user" where arguments.count == 3:
    Systems.setUser(arguments[2], name: arguments[1])
case "stop" where arguments.count == 2:
    Systems.call(["stop", arguments[1]], startsMachine: false)
case "remove" where arguments.count == 2:
    Systems.remove(arguments[1], isConfirmed: false)
case "remove" where arguments.count == 3 && arguments[1] == "--yes":
    Systems.remove(arguments[2], isConfirmed: true)
case "help", "setup", "update", "forward", "import", "export", "clone", "copy", "grow", "list", "set-default", "set-user", "stop", "status", "remove":
    failWithUsage()
case "--system" where arguments.count == 1:
    Systems.openMachineShell()
case "--system":
    CommandClient.run(Array(arguments.dropFirst()))
case "--ping" where arguments.count == 2:
    pingOnly = true
    imagePath = arguments[1]
case "--" where arguments.count > 1:
    Systems.run(Array(arguments.dropFirst()), name: Systems.defaultName, user: "")
case let word? where !word.hasPrefix("-"):
    Systems.run(arguments, name: Systems.defaultName, user: "")
default:
    failWithUsage()
}
let image = URL(fileURLWithPath: imagePath!)
/// Nil until the machine is configured, and with --ping.
var ports: PortManager?

/// What `bsdhop start` was asked for, with full paths.
@MainActor
func currentSettings() -> Settings {
    Settings(
        image: URL(fileURLWithPath: imagePath!).path, shares: shares.paths,
        forward: ports?.settings
            ?? forwardedPorts.map(\.text) + (findsPorts ? [PortManager.automaticWord] : []),
        cpus: resources.cpus,
        memory: resources.memory.description,
        stopAfter: idleLimit?.description)
}

/// The exit code to use when FreeBSD shuts down.
var exitCode: Int32 = 0

let keyboard = Pipe()
// FileHandle.nullDevice has no file descriptor, and the framework rejects it.
let installer = installsAgent ? ConsoleInstaller(keyboard: keyboard.fileHandleForWriting) : nil
let consoleOutput = pingOnly
    ? FileHandle(forWritingAtPath: "/dev/null")!
    : installer?.output.fileHandleForWriting ?? FileHandle.standardOutput
let agent = AgentClient()
let machine: VZVirtualMachine
do {
    machine = VZVirtualMachine(configuration: try makeConfiguration(
        image: image,
        shares: shares,
        resources: resources,
        console: (keyboard.fileHandleForReading, consoleOutput),
        agent: (agent.machineInput, agent.machineOutput)
    ))
} catch {
    log("cannot configure the machine: \(error)")
    exit(1)
}

var server: CommandServer?
if !pingOnly {
    do {
        server = try CommandServer(agent: agent)
    } catch let error as POSIXError where error.code == .EWOULDBLOCK {
        log("a machine is already running; see: bsdhop status")
        exit(1)
    } catch {
        log("cannot open the socket for commands: \(error)")
        exit(1)
    }
    let manager = PortManager(agent: agent)
    for pair in forwardedPorts {
        do {
            try manager.add(pair)
        } catch {
            log("cannot use port \(pair.mac) on macOS: \(PortManager.reason(error))")
            exit(1)
        }
    }
    manager.setAutomatic(findsPorts)
    ports = manager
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

var isShuttingDown = false

/// Asks the agent to shut FreeBSD down, and stops the machine by force if that
/// takes more than 2 minutes. FreeBSD itself gives its services 90 seconds. `VZVirtualMachine.requestStop()` is not used,
/// because FreeBSD did not react to it (see stage 2 in docs/plan.md).
@MainActor
func shutDownMachine() {
    guard !isShuttingDown else { return }
    isShuttingDown = true
    server?.isShuttingDown = true
    Task { @MainActor in
        // While FreeBSD is starting, nobody would read the request.
        if await agent.waitUntilReady(timeout: .seconds(60)) {
            agent.send(Frame(kind: .shutdown))
            try? await Task.sleep(for: .seconds(120))
        }
        log("the machine did not shut down in time; stopping it")
        stopMachine()
    }
}

@MainActor
func stopWhenUnused(for limit: IdleLimit) async {
    agent.markUse()
    while !isShuttingDown {
        let rest = limit.duration - agent.idleTime
        if rest <= .zero {
            log("the machine was not used for \(limit); shutting it down")
            server?.isUnused = true
            return shutDownMachine()
        }
        try? await Task.sleep(for: rest, clock: SuspendingClock())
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

/// Accepts commands and, with --console, connects the terminal with FreeBSD.
@MainActor
func start() async {
    if withConsole {
        log("machine started; press Ctrl-] to stop it")
        Terminal.enterRawMode()
        input.resume()
    } else {
        log("starting FreeBSD")
    }
    if let installer {
        if let problem = await installer.run() {
            log(problem)
            exitCode = 1
            return shutDownMachine()
        }
        // The old agent answers for one more second; its successor announces itself.
        let starts = agent.starts
        for _ in 0..<300 where agent.starts == starts {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
    let isReady = await agent.waitUntilReady(timeout: .seconds(60))
    if !isReady {
        log("the agent does not answer, so commands will not work; see README.md")
        if inBackground { log("the machine is still running; its console is in \(Background.logFile)") }
    } else if withConsole {
        log("ready for commands from another terminal window, for example: bsdhop ls /")
    } else {
        log("ready for commands, for example: bsdhop ls /")
        log("the machine runs in the background; to shut it down: bsdhop stop")
    }
    if isReady { saveSettings() }
    // With --console, somebody works in the window.
    if isReady, !withConsole, let idleLimit { Task { @MainActor in await stopWhenUnused(for: idleLimit) } }
    Background.endReporting(isReady: isReady)
}

@MainActor
func saveSettings() {
    do {
        try currentSettings().save()
    } catch {
        log("cannot remember the settings of the machine: \(error.localizedDescription)")
    }
}

/// The answer to `bsdhop status`.
@MainActor
func describeMachine() -> String {
    let state = isShuttingDown ? "shutting down" : agent.isReady ? "ready for commands" : "starting"
    let minutes = Int(Date().timeIntervalSince(startTime)) / 60
    var lines = [
        "state:    \(state)",
        "version:  \(version)",
        "image:    \(image.path)",
        "disk:     \(DiskImage.describe(image.path) ?? "missing")",
        "running:  \(minutes / 60) h \(minutes % 60) min",
        "process:  \(getpid())",
        "cpus:     \(resources.cpus)",
        "memory:   \(resources.memory)",
    ]
    if !withConsole, let idleLimit { lines.append("stops:    after \(idleLimit) without use") }
    for line in shares.description { lines.append("share:    \(line)") }
    for line in ports?.description ?? [] { lines.append("forward:  \(line)") }
    if inBackground { lines.append("console:  \(Background.logFile)") }
    return lines.joined(separator: "\n") + "\n"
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

let startTime = Date()
server?.describe = { describeMachine() }
server?.shutDown = { shutDownMachine() }
server?.forward = { request throws(PortError) in
    let answer = try ports?.perform(request) ?? ""
    // Without a request, nothing has changed.
    if !request.isEmpty { saveSettings() }
    return answer
}
// Releases the drive that bsdhop was started from.
if inBackground { chdir("/") }

// SIGTERM comes from kill, and SIGHUP when the terminal window is closed. The
// second signal stops the machine by force.
let terminations = [SIGTERM, SIGHUP].map { number in
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler {
        MainActor.assumeIsolated { isShuttingDown ? stopMachine() : shutDownMachine() }
    }
    source.resume()
    return source
}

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
