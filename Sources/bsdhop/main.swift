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

let version = "0.7.0"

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
           bsdhop suspend
               save the memory of the machine in a file and stop it; the next
               command lets its programs go on; open shells and connections end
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
           bsdhop disk
           bsdhop disk create <file.raw> <size>
           bsdhop disk add <file.raw>
           bsdhop disk remove <name>
               show, create, add or remove additional disks; each is a file on
               macOS, and /mnt/disks/<name of the file> in FreeBSD; stop the
               machine first
           bsdhop gpu [<name> or --off]
               let one system draw with the GPU of the Mac (OpenGL 4.1), take
               the GPU away, or show which system has it; needs macOS 27; stop
               the machine first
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
var disks: [String] = []
var usesGPU = false
var forwardedPorts: [PortPair] = []
var findsPorts = false
var resources = Resources()
var idleLimit: IdleLimit?
var pingOnly = false
var inBackground = false
var withConsole = false
var installsAgent = false
var imagePath: String?
/// The machine goes on from here, if it was suspended.
var suspended: Suspension?

/// Takes everything except the image from an earlier start.
@MainActor
func use(_ settings: Settings) {
    shares = Shares(settings.sharedDirectories)
    disks = settings.additionalDisks
    usesGPU = settings.usesGPU
    forwardedPorts = settings.forward.compactMap(PortPair.init)
    findsPorts = settings.forward.contains(PortManager.automaticWord)
    idleLimit = settings.stopAfter.flatMap(IdleLimit.init)
    resources.cpus = settings.cpus ?? resources.cpus
    resources.memory = settings.memory.flatMap(ByteSize.init) ?? resources.memory
}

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
    let hasOptions = arguments.count > 1 && arguments[1].hasPrefix("--")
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
        if inBackground, arguments[1] == Background.gpuOption {
            usesGPU = true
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
        case Background.diskOption where inBackground:
            disks.append(value)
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
            use(last)
        }
    } else {
        log("name the disk image: bsdhop start <disk-image.raw>")
        exit(2)
    }
    if inBackground { Background.beginReporting() }
    let path = URL(fileURLWithPath: imagePath!).path
    // Only `bsdhop disk` changes the disks, and only `bsdhop gpu` the GPU.
    if !inBackground, let last = Settings.load(), last.image == path {
        disks = last.additionalDisks
        usesGPU = last.usesGPU
    }
    if Suspension.exists(for: path) {
        guard inBackground || (!hasOptions && !withConsole) else {
            log("the machine is suspended; to let it go on: bsdhop start; to use other options, first: bsdhop stop")
            exit(1)
        }
        if let suspension = Suspension.load(for: path) {
            use(suspension.settings)
            suspended = suspension
        }
    }
    if let problem = Disks.problem(with: disks) {
        log(problem)
        exit(1)
    }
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
    CommandClient.stopMachine()
case "suspend" where arguments.count == 1:
    CommandClient.suspendMachine()
case "disk":
    Disks.run(Array(arguments.dropFirst()))
case "gpu":
    Graphics.run(Array(arguments.dropFirst()))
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
case "help", "setup", "update", "forward", "import", "export", "clone", "copy", "grow", "list", "set-default", "set-user", "stop", "suspend", "status", "remove":
    failWithUsage()
case "--system" where arguments.count == 1:
    Systems.openMachineShell()
case "--system":
    CommandClient.run(Array(arguments.dropFirst()))
case "--ping" where arguments.count == 2:
    pingOnly = true
    imagePath = arguments[1]
    if Suspension.exists(for: arguments[1]) {
        log("the machine with this image is suspended; stop it first with: bsdhop stop")
        exit(1)
    }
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
        stopAfter: idleLimit?.description,
        disks: disks.isEmpty ? nil : disks,
        gpu: usesGPU ? true : nil)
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
// --ping may run beside another machine, which needs an address of its own.
let identity = suspended?.identity ?? (pingOnly ? MachineIdentity() : .remembered())
let configuration: VZVirtualMachineConfiguration
let machine: VZVirtualMachine
var gpu: (processor: String?, problem: String?) = (nil, nil)
do {
    configuration = try makeConfiguration(
        image: image,
        disks: disks,
        identity: identity,
        shares: shares,
        resources: resources,
        console: (keyboard.fileHandleForReading, consoleOutput),
        agent: (agent.machineInput, agent.machineOutput)
    )
    if usesGPU { gpu = Graphics.add(to: configuration) }
    machine = VZVirtualMachine(configuration: configuration)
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
    guard !isShuttingDown, !isSuspending else { return }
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
        if isSuspending {
            // If that fails, the machine goes on.
            try? await Task.sleep(for: .seconds(1))
            continue
        }
        if rest <= .zero {
            log("the machine was not used for \(limit); shutting it down")
            server?.isUnused = true
            return shutDownMachine()
        }
        try? await Task.sleep(for: rest, clock: SuspendingClock())
    }
}

/// The program in FreeBSD that manages the systems.
let guestProgram = "/usr/local/libexec/bsdhop-system"
var isSuspending = false

/// Lets FreeBSD go on after a suspension, or after one that has failed.
@MainActor
func resumeGuest() async {
    let time = String(Int(Date().timeIntervalSince1970))
    if let problem = await GuestCommand.run([guestProgram, "resume", time], with: agent, timeout: .seconds(30)) {
        log("cannot prepare FreeBSD after the suspension: \(problem)")
    }
    agent.isPreparing = false
}

/// Saves the memory of the machine and ends this process. Returns only if that is
/// not possible, and then the machine goes on.
@MainActor
func suspendMachine() async -> String {
    guard #available(macOS 14, *) else { return "suspending needs macOS 14 or later" }
    guard !withConsole else { return "a machine started with --console cannot be suspended" }
    guard !usesGPU else {
        return "a machine with the GPU cannot be suspended; to remove the GPU: bsdhop stop; bsdhop gpu --off"
    }
    guard agent.isReady else { return "FreeBSD is still starting; try again in a moment" }
    guard !isShuttingDown, !isSuspending else { return "the machine is already stopping" }
    do { try configuration.validateSaveRestoreSupport() } catch {
        return "macOS cannot suspend this machine: \(error.localizedDescription)"
    }
    isSuspending = true
    server?.isSuspending = true
    var settings = currentSettings()
    settings.image = image.path
    ports?.setAutomatic(false)
    log("suspending the machine")

    func goOn(_ problem: String) async -> String {
        try? Suspension.discard(for: image.path)
        await resumeGuest()
        ports?.setAutomatic(settings.forward.contains(PortManager.automaticWord))
        isSuspending = false
        server?.isSuspending = false
        log("cannot suspend the machine: \(problem)")
        return "cannot suspend the machine, so it goes on: \(problem)"
    }

    // Programs that use the shared directory should end before it disappears.
    let reason = "the machine was suspended; the command has ended"
    guard await agent.cancelAll(reason) else { return await goOn("the agent does not answer") }
    agent.isPreparing = true
    if let problem = await GuestCommand.run([guestProgram, "suspend"], with: agent, timeout: .seconds(60)) {
        return await goOn(problem)
    }
    guard await agent.cancelAll(reason) else { return await goOn("the agent does not answer") }
    do {
        try await machine.pause()
        do {
            try await machine.saveMachineStateTo(url: Suspension.partial(for: image.path))
        } catch {
            try await machine.resume()
            throw error
        }
    } catch {
        return await goOn(error.localizedDescription)
    }
    // From here on, the memory is saved, and the disks must not change any more.
    do {
        try await machine.stop()
        let states = ([image.path] + disks).map { ($0, Suspension.DiskState($0)) }
        try Suspension(
            settings: settings, identity: identity, lastStream: agent.lastID,
            disks: Dictionary(uniqueKeysWithValues: states).compactMapValues { $0 }
        ).save()
    } catch {
        log("cannot save the state of the machine, so it will start again: \(error.localizedDescription)")
        try? Suspension.discard(for: image.path)
        finish(1)
    }
    log("the machine is suspended")
    finish(0)
}

/// Lets a suspended machine go on. Returns false if it has to start from the beginning.
@MainActor
func resumeMachine(_ suspension: Suspension) async -> Bool {
    guard #available(macOS 14, *) else { return false }
    guard suspension.hasSameDisks else {
        log("a disk has changed since the machine was suspended, so its memory cannot be used")
        return false
    }
    do {
        try await machine.restoreMachineStateFrom(url: Suspension.memory(for: image.path))
    } catch {
        // The key for the memory is not available then, but it will be again.
        if Suspension.isScreenLocked {
            log("macOS does not open the saved memory while the screen is locked; unlock the Mac and try again")
            finish(1)
        }
        log("macOS cannot use the memory of the suspended machine: \(error.localizedDescription)")
        return false
    }
    do {
        // The disk changes from now on, so the same memory must never be used again.
        try Suspension.discard(for: image.path)
        agent.lastID = suspension.lastStream
        agent.isPreparing = true
        try await machine.resume()
    } catch {
        log("cannot resume the machine: \(error.localizedDescription)")
        finish(1)
    }
    return true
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
func start(isResumed: Bool) async {
    if withConsole {
        log("machine started; press Ctrl-] to stop it")
        Terminal.enterRawMode()
        input.resume()
    } else {
        log(isResumed ? "resuming FreeBSD" : "starting FreeBSD")
    }
    if isResumed, await agent.waitForAnswer(timeout: .seconds(60)) { await resumeGuest() }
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
        log("the agent does not answer, so commands will not work; to install it again: bsdhop stop; bsdhop setup")
        if inBackground { log("the machine is still running; its console is in \(Background.logFile)") }
    } else if withConsole {
        log("ready for commands from another terminal window, for example: bsdhop ls /")
    } else {
        log("ready for commands, for example: bsdhop ls /")
        log("the machine runs in the background; to shut it down: bsdhop stop")
    }
    if isReady {
        saveSettings()
        await checkDisks()
        await checkGPU()
    }
    // With --console, somebody works in the window.
    if isReady, !withConsole, let idleLimit { Task { @MainActor in await stopWhenUnused(for: idleLimit) } }
    Background.endReporting(isReady: isReady)
}

/// Disks that FreeBSD could not mount.
var unusableDisks: Set<String> = []

/// FreeBSD mounts the disks when it starts, but nobody sees its messages.
@MainActor
func checkDisks() async {
    for disk in disks {
        guard let problem = await problem(withDisk: disk) else { continue }
        unusableDisks.insert(disk)
        log(Background.warning + problem.replacingOccurrences(of: "bsdhop: ", with: ""))
    }
}

/// Also mounts the disk, if that has become possible.
@MainActor
func problem(withDisk disk: String) async -> String? {
    await GuestCommand.run([guestProgram, "check-disk", Disks.name(of: disk)], with: agent, timeout: .seconds(30))
}

/// The machine also starts if the GPU does not work.
@MainActor
func checkGPU() async {
    guard usesGPU else { return }
    if gpu.problem == nil {
        gpu.problem = await GuestCommand.run([guestProgram, "check-gpu"], with: agent, timeout: .seconds(30))
    }
    guard let problem = gpu.problem else { return }
    log(Background.warning + "the GPU does not work: " + problem.replacingOccurrences(of: "bsdhop: ", with: ""))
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
    let state = isShuttingDown ? "shutting down" : isSuspending ? "suspending" : agent.isReady ? "ready for commands" : "starting"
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
    for line in Disks.describe(disks, unusable: unusableDisks) { lines.append("attached: \(line)") }
    if usesGPU { lines.append("gpu:      \(gpu.problem ?? "\(gpu.processor ?? ""); see: bsdhop gpu")") }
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
server?.describe = {
    // Somebody may have formatted or repaired the disk since the last time.
    for disk in unusableDisks where agent.isReady && !isSuspending && !isShuttingDown {
        if await problem(withDisk: disk) == nil { unusableDisks.remove(disk) }
    }
    return describeMachine()
}
server?.shutDown = { shutDownMachine() }
server?.suspend = { await suspendMachine() }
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
        MainActor.assumeIsolated {
            // Stopping by force now would lose data for nothing.
            if isSuspending { return }
            isShuttingDown ? stopMachine() : shutDownMachine()
        }
    }
    source.resume()
    return source
}

Task { @MainActor in
    if let suspended, await resumeMachine(suspended) { return await start(isResumed: true) }
    do {
        // The disk is about to change, so a saved memory is useless.
        if !pingOnly { try Suspension.discard(for: image.path) }
        try await machine.start()
    } catch {
        log("cannot start the machine: \(error)")
        finish(1)
    }
    if pingOnly { await ping() } else { await start(isResumed: false) }
}

RunLoop.main.run()
