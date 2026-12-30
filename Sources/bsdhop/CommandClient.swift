import Foundation

/// Runs one command through `bsdhop start`, like `ssh host command`.
///
/// One thread reads the standard input, and the calling thread writes the output.
final class CommandClient: @unchecked Sendable {
    /// The exit code for errors of bsdhop itself, as in ssh.
    static let ownError: Int32 = 255

    /// Called with the exit code before the program ends. Set before `run`.
    nonisolated(unsafe) static var whenDone: ((Int32) -> Void)?
    /// True if the caller explains the state of the machine itself.
    nonisolated(unsafe) static var hidesWarnings = false

    private let socket: Int32
    private let writeLock = NSLock()
    /// Guards `inputCredit`.
    private let credit = NSCondition()
    private var inputCredit = Frame.window
    /// True if the connection should end because the machine stops.
    private var isStopping = false
    private var signals: [any DispatchSourceSignal] = []

    private init(socket: Int32) { self.socket = socket }

    /// Runs `bsdhop status`, `bsdhop stop` or `bsdhop forward`.
    static func ask(_ kind: Frame.Kind, _ request: String = "") -> Never {
        guard let socket = CommandSocket.connect() else {
            if kind == .status {
                print(StoppedMachine.describe(), terminator: "")
            } else {
                report("no machine is running")
            }
            exit(1)
        }
        let client = CommandClient(socket: socket)
        client.isStopping = kind == .shutdown || kind == .suspend
        client.send(Frame(kind: kind, payload: Array(request.utf8)))
        client.receive()
    }

    /// Runs `bsdhop stop`. A suspended machine goes on first, so that FreeBSD can
    /// save the files of its programs and shut down.
    static func stopMachine() -> Never {
        if !CommandSocket.isMachineRunning, let settings = Settings.load(), Suspension.exists(for: settings.image) {
            close(startMachine())
        }
        ask(.shutdown)
    }

    /// Runs `bsdhop suspend`.
    static func suspendMachine() -> Never {
        whenDone = { code in
            guard code == 0 else { return }
            guard let settings = Settings.load(), Suspension.exists(for: settings.image) else {
                fail("the machine has stopped, but it is not suspended; see \(Background.logFile)")
            }
            report("the machine is suspended; the next command lets it go on")
        }
        ask(.suspend)
    }

    /// Runs a command. With `inTerminal`, it gets a terminal in FreeBSD that
    /// behaves like this terminal window.
    ///
    /// If no machine is running, starts it as the last time.
    static func run(
        _ words: [String], inTerminal: Bool = false, startsMachine: Bool = true
    ) -> Never {
        var payload = words.flatMap { (word: String) -> [UInt8] in Array(word.utf8) + [0] }
        guard payload.count <= Frame.maxExec else { fail("the command is too long") }
        guard let socket = connect() ?? (startsMachine ? startMachine() : nil) else {
            report("no machine is running")
            exit(1)
        }
        let client = CommandClient(socket: socket)
        if inTerminal {
            let type = ProcessInfo.processInfo.environment["TERM"] ?? "xterm"
            payload = Terminal.size + Array(type.utf8) + [0] + payload
            client.send(Frame(kind: .terminal, payload: payload))
            client.followWindow()
            Terminal.enterRawMode()
        } else {
            client.send(Frame(kind: .exec, payload: payload))
            client.forwardSignals()
        }
        Thread.detachNewThread { client.forwardInput() }
        client.receive()
    }

    /// Connects to a machine that will not stop before the command starts. If it is
    /// stopping because nobody used it, waits for the end and returns nil.
    private static func connect() -> Int32? {
        guard let socket = CommandSocket.connect() else { return nil }
        _ = writeAll(Array(Frame(kind: .use).encoded), to: socket)
        var decoder = FrameDecoder()
        var buffer = [UInt8](repeating: 0, count: 256)
        var isStopping = false
        while true {
            let count = read(socket, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else {
                close(socket)
                return nil
            }
            for frame in decoder.push(buffer.prefix(count)) where frame.kind == .use {
                if frame.payload == [1] { return socket }
                if !isStopping { report("the machine is stopping, because it was not used; waiting for the end") }
                isStopping = true
            }
        }
    }

    private static func startMachine() -> Int32 {
        guard let settings = Settings.load() else {
            fail("there is no FreeBSD yet; to download it, run: bsdhop setup")
        }
        guard FileManager.default.fileExists(atPath: settings.image) else {
            fail("cannot start the machine: there is no \(settings.image); is its drive connected?")
        }
        report(Suspension.exists(for: settings.image)
            ? "resuming FreeBSD" : "starting FreeBSD; this takes about 15 seconds")
        var messages = ""
        _ = Background.launch(settings) { messages += $0 }
        for line in messages.split(whereSeparator: \.isNewline) where !hidesWarnings && line.hasPrefix("bsdhop: \(Background.warning)") {
            report(String(line.dropFirst("bsdhop: ".count)))
        }
        // The start also fails if another command is starting the machine. Its
        // socket then appears in a moment, and `bsdhop start` lets us wait there.
        for _ in 0..<30 {
            if let socket = CommandSocket.connect() { return socket }
            usleep(100_000)
        }
        FileHandle.standardError.write(Data(messages.utf8))
        fail("the machine did not start")
    }

    private static func end(_ code: Int32) -> Never {
        whenDone?(code)
        exit(code)
    }

    private static func fail(_ message: String) -> Never {
        report(message)
        end(ownError)
    }

    private static func report(_ message: String) {
        // In raw mode, a new line would not start at the left edge.
        Terminal.restore()
        FileHandle.standardError.write(Data("bsdhop: \(message)\n".utf8))
    }

    private func send(_ frame: Frame) {
        writeLock.lock()
        defer { writeLock.unlock() }
        // If this fails, the connection is lost, and receive() reports it.
        _ = Self.writeAll(Array(frame.encoded), to: socket)
    }

    private static func writeAll(_ bytes: [UInt8], to descriptor: Int32) -> Bool {
        var offset = 0
        while offset < bytes.count {
            let count = bytes[offset...].withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return false }
            offset += count
        }
        return true
    }

    /// Ctrl-C and similar go to the command. bsdhop ends when the command does.
    private func forwardSignals() {
        for number in [SIGINT, SIGTERM, SIGQUIT, SIGHUP] {
            on(number) { [self] in send(Frame(kind: .signal, payload: [UInt8(number)])) }
        }
    }

    /// In a terminal session, Ctrl-C is a key that goes to FreeBSD like any
    /// other. Real signals, such as from a closed window, end only bsdhop, and
    /// then `bsdhop start` ends the session.
    private func followWindow() {
        on(SIGWINCH) { [self] in send(Frame(kind: .resize, payload: Terminal.size)) }
        for number in [SIGINT, SIGTERM, SIGQUIT, SIGHUP] {
            on(number) { exit(128 + number) }
        }
    }

    private func on(_ number: Int32, _ action: @escaping @Sendable () -> Void) {
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
        source.setEventHandler(handler: action)
        source.resume()
        signals.append(source)
    }

    private func forwardInput() {
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            credit.lock()
            while inputCredit == 0 { credit.wait() }
            let allowed = min(buffer.count, inputCredit)
            credit.unlock()

            let count = read(STDIN_FILENO, &buffer, allowed)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { break }
            credit.lock()
            inputCredit -= count
            credit.unlock()
            send(Frame(kind: .stdin, payload: Array(buffer.prefix(count))))
        }
        send(Frame(kind: .stdin))
    }

    private func receive() -> Never {
        var decoder = FrameDecoder()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = read(socket, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            if count == 0, isStopping { Self.end(0) }
            guard count > 0 else { Self.fail("lost the connection to the machine") }
            for frame in decoder.push(buffer.prefix(count)) { handle(frame) }
        }
    }

    private func handle(_ frame: Frame) {
        switch frame.kind {
        case .stdout, .stderr:
            // If our output is a closed pipe, SIGPIPE ends the program here,
            // and `bsdhop start` tells the command.
            let descriptor = frame.kind == .stdout ? STDOUT_FILENO : STDERR_FILENO
            guard Self.writeAll(frame.payload, to: descriptor) else {
                Self.fail("cannot write the output: \(String(cString: strerror(errno)))")
            }
            send(.credit(frame.payload.count))
        case .credit:
            credit.lock()
            inputCredit += frame.number
            credit.signal()
            credit.unlock()
        case .exit:
            Self.end(Int32(frame.payload.first ?? 255))
        case .failed:
            Self.report(String(decoding: frame.payload.dropFirst(), as: UTF8.self))
            Self.end(Int32(frame.payload.first ?? 255))
        default:
            break
        }
    }
}
