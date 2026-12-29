import Foundation

/// Separate FreeBSD systems, each in a jail. The work is done in FreeBSD by
/// guest/bsdbox-system.sh.
enum Systems {
    private static let program = "/usr/local/libexec/bsdbox-system"

    /// Stands for the default system in the arguments of the program.
    static let defaultName = "@default"

    static func call(_ arguments: [String], startsMachine: Bool = true) -> Never {
        CommandClient.run([program] + arguments, startsMachine: startsMachine)
    }

    static func openShell(name: String) -> Never {
        openShell([program, "shell", name])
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
        FileHandle.standardError.write(Data("bsdbox: importing; this takes up to a minute\n".utf8))
        call(["import", name])
    }

    static func remove(_ name: String, isConfirmed: Bool) -> Never {
        if !isConfirmed {
            guard isatty(STDIN_FILENO) == 1 else {
                fail("to delete \(name) without a question, use: bsdbox remove --yes \(name)")
            }
            print("This deletes the system \(name) with all its files. Type its name to confirm: ", terminator: "")
            fflush(stdout)
            guard readLine() == name else { fail("nothing was deleted") }
        }
        call(["remove", name])
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("bsdbox: \(message)\n".utf8))
        exit(1)
    }
}
