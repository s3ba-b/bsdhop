import Foundation

/// Runs the machine in a process of its own, which outlives the terminal window.
enum Background {
    /// The option that marks the background process. Only bsdhop itself uses it.
    static let option = "--background"
    /// Also installs the agent through the console.
    static let installOption = "--install-agent"
    /// Names an additional disk. People use `bsdhop disk` instead.
    static let diskOption = "--disk"
    /// Adds the graphics device. People use `bsdhop gpu` instead.
    static let gpuOption = "--gpu"
    /// Begins messages that people also see when a command starts the machine.
    static let warning = "warning: "
    /// Everything FreeBSD prints on its console, and the messages of bsdhop.
    static let logFile = CommandSocket.directory.appendingPathComponent("machine.log").path

    /// Where the background process finds the pipe to the waiting `bsdhop start`.
    private static let reportDescriptor: Int32 = 3
    private static let readyMark: UInt8 = 0
    @MainActor private static var isReporting = false

    /// Starts the background process, and returns when FreeBSD accepts commands
    /// or the start has failed. `onMessage` gets everything the process reports.
    static func launch(
        _ settings: Settings, installing: Bool = false, onMessage: (String) -> Void
    ) -> Bool {
        var report: [Int32] = [0, 0]
        let log: Int32
        do {
            try CommandSocket.createDirectory()
            log = open(logFile, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0o600)
            guard log >= 0, pipe(&report) == 0 else { throw CommandSocket.currentError() }
            try spawn(
                ["start", option] + (installing ? [installOption] : []) + settings.arguments, log: log, report: report[1])
        } catch {
            onMessage("bsdhop: cannot start the background process: \(error.localizedDescription)\n")
            return false
        }
        close(report[1])

        var isReady = false
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = read(report[0], &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else {
                close(report[0])
                return isReady
            }
            isReady = isReady || buffer.prefix(count).contains(readyMark)
            let text = buffer.prefix(count).filter { $0 != readyMark }
            onMessage(String(decoding: text, as: UTF8.self))
        }
    }

    private static func spawn(_ arguments: [String], log: Int32, report: Int32) throws {
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, log, STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, log, STDERR_FILENO)
        posix_spawn_file_actions_adddup2(&actions, report, reportDescriptor)

        // In a session of its own, the process gets no signals from the terminal.
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(
            &attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))

        guard let program = Bundle.main.executablePath else { throw POSIXError(.ENOENT) }
        var argv = ([program] + arguments).map { strdup($0) }
        argv.append(nil)
        defer { argv.forEach { free($0) } }
        var process: pid_t = 0
        let error = posix_spawn(&process, program, &actions, &attributes, argv, environ)
        guard error == 0 else { throw POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO) }
    }

    /// Called in the background process before it prints anything.
    @MainActor static func beginReporting() {
        signal(SIGPIPE, SIG_IGN)
        _ = fcntl(reportDescriptor, F_SETFD, FD_CLOEXEC)
        isReporting = true
    }

    /// Empties the log of the previous machine. Called only when it is certain that
    /// no other machine is running, because that one would lose its log.
    @MainActor static func clearLog() {
        guard isReporting else { return }
        ftruncate(STDOUT_FILENO, 0)
    }

    @MainActor static func report(_ message: String) {
        guard isReporting else { return }
        write(message, to: reportDescriptor)
    }

    /// Lets the waiting `bsdhop start` end.
    @MainActor static func endReporting(isReady: Bool) {
        guard isReporting else { return }
        if isReady { write("\0", to: reportDescriptor) }
        isReporting = false
        close(reportDescriptor)
    }

    /// Ignores errors: a terminal or a pipe may be gone.
    static func write(_ text: String, to descriptor: Int32) {
        let bytes = Array(text.utf8)
        _ = Darwin.write(descriptor, bytes, bytes.count)
    }
}
