import Foundation

/// Separate FreeBSD systems, each in a jail. The work is done in FreeBSD by
/// guest/bsdhop-system.sh.
enum Systems {
    private static let program = "/usr/local/libexec/bsdhop-system"

    /// Stands for the default system in the arguments of the program.
    static let defaultName = "@default"

    static func call(_ arguments: [String], startsMachine: Bool = true) -> Never {
        CommandClient.run([program] + arguments, startsMachine: startsMachine)
    }

    /// The directory in FreeBSD that shows the current directory, or nothing if it
    /// is not in the shared one.
    private static var directory: String {
        // The machine may still have to start; it then uses the same settings.
        guard let share = Settings.load()?.share, let real = realpath(share, nil) else { return "" }
        defer { free(real) }
        let current = FileManager.default.currentDirectoryPath
        guard let realCurrent = realpath(current, nil) else { return "" }
        defer { free(realCurrent) }
        let (outer, inner) = (String(cString: real), String(cString: realCurrent))
        guard inner == outer || inner.hasPrefix(outer + "/") else { return "" }
        return "/mnt/mac" + inner.dropFirst(outer.count)
    }

    /// The name for a new user in FreeBSD: the one from macOS, if FreeBSD can use it.
    private static var userName: String {
        let name = NSUserName().lowercased()
        let isUsable = name.wholeMatch(of: /[a-z_][a-z0-9_-]{0,31}/) != nil
        // These accounts exist in every FreeBSD and have another purpose.
        let taken = ["root", "toor", "daemon", "operator", "bin", "tty", "kmem", "games", "news",
            "man", "sshd", "smmsp", "mailnull", "bind", "unbound", "proxy", "uucp", "pop", "www",
            "auditdistd", "ntpd", "hast", "tests", "nobody"]
        return isUsable && !taken.contains(name) && !name.hasPrefix("_") ? name : "user"
    }

    static func setUser(_ user: String, name: String) -> Never {
        call(["set-user", name, user, String(getuid())])
    }

    /// Runs a command in a system. It gets a terminal if everything it uses is
    /// one, so data in pipes and files stays exactly as the command writes it.
    static func run(_ words: [String], name: String, user: String) -> Never {
        let inTerminal = [STDIN_FILENO, STDOUT_FILENO, STDERR_FILENO].allSatisfy { isatty($0) == 1 }
            // In the background (`&`), a command may not change the terminal.
            && tcgetpgrp(STDIN_FILENO) == getpgrp()
        CommandClient.run([program, "run", name, user, directory] + words, inTerminal: inTerminal)
    }

    static func openShell(name: String, user: String) -> Never {
        openShell([program, "shell", name, user, directory])
    }

    /// Opens a shell in the machine itself, outside of all systems.
    static func openMachineShell() -> Never {
        openShell(["/usr/bin/su", "-l", "root"])
    }

    /// Without a terminal, the shell reads commands from the input.
    private static func openShell(_ words: [String]) -> Never {
        let inTerminal = isatty(STDIN_FILENO) == 1 && isatty(STDOUT_FILENO) == 1
        CommandClient.run(words, inTerminal: inTerminal)
    }

    static func importArchive(_ path: String, name: String) -> Never {
        let archive = open(path, O_RDONLY)
        guard archive >= 0 else {
            fail("cannot open \(path): \(String(cString: strerror(errno)))")
        }
        // The archive becomes the input of the command in FreeBSD.
        dup2(archive, STDIN_FILENO)
        FileHandle.standardError.write(Data("bsdhop: importing; this takes up to a minute\n".utf8))
        call(["import", name, userName, String(getuid())])
    }

    /// Writes the system to a new file. Until it is complete, the file has
    /// another name, and it is deleted if anything goes wrong.
    static func export(_ name: String, to path: String) -> Never {
        guard access(path, F_OK) != 0 else { fail("\(path) already exists") }
        let partial = path + ".partial"
        let archive = open(partial, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        guard archive >= 0 else {
            fail("cannot create \(partial): \(String(cString: strerror(errno)))")
        }
        dup2(archive, STDOUT_FILENO)
        FileHandle.standardError.write(Data("bsdhop: exporting; this can take 2 minutes\n".utf8))
        CommandClient.whenDone = { code in
            guard code == 0 else {
                unlink(partial)
                return
            }
            // Unlike rename, this never replaces a file.
            guard fsync(archive) == 0, renamex_np(partial, path, UInt32(RENAME_EXCL)) == 0 else {
                fail("cannot save \(path): \(String(cString: strerror(errno))); the copy is in \(partial)")
            }
            FileHandle.standardError.write(Data("bsdhop: exported \(name) to \(path)\n".utf8))
        }
        call(["export", name])
    }

    static func remove(_ name: String, isConfirmed: Bool) -> Never {
        if !isConfirmed {
            guard isatty(STDIN_FILENO) == 1 else {
                fail("to delete \(name) without a question, use: bsdhop remove --yes \(name)")
            }
            print("This deletes the system \(name) with all its files. Type its name to confirm: ", terminator: "")
            fflush(stdout)
            guard readLine() == name else { fail("nothing was deleted") }
        }
        call(["remove", name])
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("bsdhop: \(message)\n".utf8))
        exit(1)
    }
}
