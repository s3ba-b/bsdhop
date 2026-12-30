import Foundation

/// Updates the program and the files in FreeBSD, with a snapshot in between.
/// The files are replaced by install.sh, as in an installation.
enum Update {
    static func run(isConfirmed: Bool) -> Never {
        guard let installation = Installation.current, let files = Installation.files else {
            fail("update works only in a bsdhop that was installed with install.sh")
        }
        guard let settings = Settings.load(), Setup.unfinishedDirectory == nil else {
            fail("FreeBSD is not ready yet; run first: bsdhop setup")
        }
        guard FileManager.default.fileExists(atPath: settings.image) else {
            fail("there is no \(settings.image); is its drive connected?")
        }
        let newest = newestVersion()
        guard version.compare(newest, options: .numeric) == .orderedAscending else {
            print("bsdhop \(version) is the newest version")
            exit(0)
        }
        report("updating from \(version) to \(newest)")

        if CommandSocket.isMachineRunning || Suspension.exists(for: settings.image) {
            if !isConfirmed { confirmStop() }
            report("stopping the machine")
            guard Program.bsdhop(["stop"]) == 0 else { fail("cannot stop the machine; nothing was changed") }
        }
        // With this name, a snapshot can only be from an update that has stopped
        // before it changed anything. The machine may have changed since then.
        let snapshot = "before-update-to-\(newest)"
        if Snapshots.exists(snapshot) {
            guard Program.bsdhop(["snapshot", "remove", "--yes", snapshot]) == 0 else {
                fail("cannot replace the snapshot \(snapshot); nothing was changed")
            }
        }
        guard Program.bsdhop(["snapshot", "create", snapshot]) == 0 else {
            fail("there is no snapshot, so nothing was changed; to update without one, see README.md")
        }
        setenv("BSDHOP_PREFIX", installation.prefix.path, 1)
        guard Program.run("/bin/sh", [files.appendingPathComponent("install.sh").path], in: "/") == 0 else {
            fail("the update has failed; the machine from before it is in the snapshot \(snapshot)")
        }
        report("""
            if something does not work, go back to the old state of the machine: bsdhop stop; \
            bsdhop snapshot restore \(snapshot); bsdhop setup
            """)
        report("if everything works, delete the snapshot: bsdhop snapshot remove \(snapshot)")
        exit(0)
    }

    private static func newestVersion() -> String {
        // The tests take it from a local directory, like install.sh.
        let from = ProcessInfo.processInfo.environment["BSDHOP_RELEASE"]
            ?? "https://github.com/s3ba-b/bsdhop/releases/latest/download"
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        process.arguments = ["-fsSL", "\(from)/bsdhop-macos-arm64.version"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { fail("cannot run curl") }
        let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        // It becomes a part of a file name.
        guard process.terminationStatus == 0, text.wholeMatch(of: /[0-9]{1,4}(\.[0-9]{1,4}){2}/) != nil else {
            fail("cannot find out the newest version; nothing was changed")
        }
        return text
    }

    private static func confirmStop() {
        guard isatty(STDIN_FILENO) == 1 else {
            fail("the machine is running; to stop it and update without a question, use: bsdhop update --yes")
        }
        print("The update stops the machine, and with it all programs in FreeBSD. Type yes to go on: ", terminator: "")
        fflush(stdout)
        guard readLine() == "yes" else { fail("nothing was changed") }
    }

    private static func report(_ message: String) {
        FileHandle.standardError.write(Data("bsdhop: \(message)\n".utf8))
    }

    private static func fail(_ message: String) -> Never {
        report(message)
        exit(1)
    }
}
