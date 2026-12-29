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
        finish(0)
    }

    func virtualMachine(_ virtualMachine: VZVirtualMachine, didStopWithError error: any Error) {
        log("the machine stopped with an error: \(error)")
        finish(1)
    }
}

guard CommandLine.arguments.count == 2 else {
    log("usage: bsdbox <disk-image.raw>")
    exit(2)
}

let keyboard = Pipe()
let machine: VZVirtualMachine
do {
    machine = VZVirtualMachine(configuration: try makeConfiguration(
        image: URL(fileURLWithPath: CommandLine.arguments[1]),
        serialInput: keyboard.fileHandleForReading,
        serialOutput: .standardOutput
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
            finish(error == nil ? 0 : 1)
        }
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
        log("machine started; press Ctrl-] to stop it")
        Terminal.enterRawMode()
        input.resume()
    }
}

RunLoop.main.run()
