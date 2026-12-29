import Foundation

/// Installs the agent in a FreeBSD image that has none, or an old one, by typing
/// on the console of the machine as a person would.
@MainActor
final class ConsoleInstaller {
    /// Gets everything FreeBSD prints on its console.
    let output = Pipe()
    private let keyboard: FileHandle
    private let source: any DispatchSourceRead
    private var text = ""

    init(keyboard: FileHandle) {
        self.keyboard = keyboard
        source = DispatchSource.makeReadSource(
            fileDescriptor: output.fileHandleForReading.fileDescriptor, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.readAvailable() }
        }
        source.resume()
    }

    /// Returns nil after success, or what went wrong.
    func run() async -> String? {
        guard await wait(for: ["login:"], seconds: 120) != nil else {
            return "FreeBSD did not ask for a login"
        }
        type("root")
        switch await wait(for: ["# ", "Password:"], seconds: 30) {
        case "# ": break
        case nil: return "FreeBSD did not accept the login"
        default:
            return "root has a password in FreeBSD, so the agent has to be installed by hand:"
                + " bsdhop start --console, and then: sh /boot/efi/bsdhop/install.sh"
        }
        // The quotes keep the answer from being found in the typed command.
        type("sh /boot/efi/bsdhop/install.sh && echo INSTALL''ED || echo FAIL''ED")
        let answer = await wait(for: ["INSTALLED", "FAILED"], seconds: 60)
        type("exit")
        return answer == "INSTALLED" ? nil : "the installation in FreeBSD failed"
    }

    private func type(_ line: String) {
        text = ""
        keyboard.write(Data((line + "\r").utf8))
    }

    /// Returns the first of the texts that appears.
    private func wait(for texts: [String], seconds: Int) async -> String? {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(seconds)
        while clock.now < deadline {
            if let found = texts.first(where: { text.contains($0) }) { return found }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    private func readAvailable() {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let count = read(output.fileHandleForReading.fileDescriptor, &buffer, buffer.count)
        guard count > 0 else { return source.cancel() }
        text += String(decoding: buffer.prefix(count), as: UTF8.self)
        _ = write(STDOUT_FILENO, buffer, count)
    }
}
