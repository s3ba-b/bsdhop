import Foundation

/// The files that install.sh creates: `lib/bsdhop` and the link `bin/bsdhop`,
/// both in one directory, usually ~/.local.
struct Installation {
    let prefix: URL
    /// The directory with the program and all its files.
    var directory: URL { prefix.appendingPathComponent("lib/bsdhop") }
    var link: URL { prefix.appendingPathComponent("bin/bsdhop") }

    /// bin/bsdhop is a link into the directory with the other files.
    private static let program = URL(fileURLWithPath: Bundle.main.executablePath ?? "").resolvingSymlinksInPath()

    /// The files for FreeBSD, or nil in a program that was only built.
    static var files: URL? {
        let files = program.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("share")
        let agent = files.appendingPathComponent("guest/bsdhop-agent")
        return FileManager.default.fileExists(atPath: agent.path) ? files : nil
    }

    /// Nil if this program is not where install.sh puts it, for example in dist/.
    static var current: Installation? {
        guard let files else { return nil }
        let directory = files.deletingLastPathComponent()
        let library = directory.deletingLastPathComponent()
        guard directory.lastPathComponent == "bsdhop", library.lastPathComponent == "lib" else { return nil }
        let installation = Installation(prefix: library.deletingLastPathComponent())
        guard installation.link.resolvingSymlinksInPath().path == program.path else { return nil }
        return installation
    }
}
