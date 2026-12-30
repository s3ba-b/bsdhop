import Foundation

/// macOS commands that run a command in FreeBSD. Each is a small sh script next
/// to the link `bin/bsdhop`, so the shell finds it in the same way.
enum Aliases {
    /// The second line of each script. Other files are never changed or deleted.
    private static let mark = "# Created by bsdhop alias: "

    static func run(_ arguments: [String]) -> Never {
        guard let installation = Installation.current else {
            fail("aliases need a bsdhop that was installed with install.sh")
        }
        if arguments.isEmpty { list(installation) }
        if arguments[0] == "--remove" {
            guard arguments.count == 2 else { failWithUsage() }
            remove(arguments[1], installation)
        }
        create(arguments[0], Array(arguments.dropFirst()), installation)
    }

    /// The scripts of all aliases.
    static func files(in installation: Installation) -> [URL] {
        let directory = installation.link.deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.sorted().map { directory.appendingPathComponent($0) }.filter { describe($0) != nil }
    }

    private static func list(_ installation: Installation) -> Never {
        let files = files(in: installation)
        if files.isEmpty { print("no aliases; to create one: bsdhop alias <name> <command>") }
        let width = files.map(\.lastPathComponent.count).max() ?? 0
        for file in files {
            let name = file.lastPathComponent.padding(toLength: width, withPad: " ", startingAt: 0)
            print("\(name)  \(describe(file) ?? "")")
        }
        exit(0)
    }

    private static func create(_ name: String, _ words: [String], _ installation: Installation) -> Never {
        guard isName(name) else {
            fail("the name of an alias can contain only letters, digits, and . _ + - after the first character")
        }
        var words = words
        var options: [String] = []
        while let option = words.first, ["-d", "-u"].contains(option) {
            guard words.count > 1, !words[1].isEmpty else { failWithUsage() }
            options += words.prefix(2)
            words.removeFirst(2)
        }
        if words.first == "--" {
            words.removeFirst()
            if words.isEmpty { failWithUsage() }
        } else if words.first?.hasPrefix("-") == true {
            failWithUsage()
        }
        if words.isEmpty { words = [name] }

        let file = installation.link.deletingLastPathComponent().appendingPathComponent(name)
        if describe(file) != nil {
            fail("the alias \(name) already exists; to delete it: bsdhop alias --remove \(name)")
        }
        // An alias for tar, for example, would also reach scripts that need the one from macOS.
        if let other = existingProgram(name, except: file.deletingLastPathComponent().path) {
            fail("macOS already has the command \(name) in \(other); choose another name")
        }

        // A line break would end the comment.
        let description = (options + words).map(quoteIfNeeded).joined(separator: " ")
            .components(separatedBy: .newlines).joined(separator: " ")
        let command = ([installation.link.path] + options + ["--"] + words).map(quote).joined(separator: " ")
        let script = "#!/bin/sh\n\(mark)\(description)\nexec \(command) \"$@\"\n"
        // With O_EXCL, this never replaces a file.
        let descriptor = open(file.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o755)
        guard descriptor >= 0 else {
            if errno == EEXIST { fail("\(file.path) already exists, and it is not an alias") }
            fail("cannot create \(file.path): \(String(cString: strerror(errno)))")
        }
        do {
            try FileHandle(fileDescriptor: descriptor).write(contentsOf: Data(script.utf8))
        } catch {
            unlink(file.path)
            fail("cannot write \(file.path): \(error.localizedDescription)")
        }
        print("\(name) now runs in FreeBSD: \(description)")
        let directory = file.deletingLastPathComponent().path
        if !searchPath.contains(directory) {
            print("Your shell does not look for programs in \(directory) yet, so for now write \(file.path)")
        }
        exit(0)
    }

    private static func remove(_ name: String, _ installation: Installation) -> Never {
        let file = installation.link.deletingLastPathComponent().appendingPathComponent(name)
        guard isName(name), describe(file) != nil else { fail("there is no alias \(name)") }
        guard unlink(file.path) == 0 else {
            fail("cannot delete \(file.path): \(String(cString: strerror(errno)))")
        }
        print("the alias \(name) is deleted")
        exit(0)
    }

    /// The command of an alias, or nil if the file is something else.
    private static func describe(_ file: URL) -> String? {
        var state = stat()
        guard lstat(file.path, &state) == 0, state.st_mode & S_IFMT == S_IFREG,
            let handle = FileHandle(forReadingAtPath: file.path),
            // Other programs in the directory can be large.
            let start = try? handle.read(upToCount: 4096)
        else { return nil }
        let lines = String(decoding: start, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count > 2, lines[0] == "#!/bin/sh", lines[1].hasPrefix(mark) else { return nil }
        return String(lines[1].dropFirst(mark.count))
    }

    private static func isName(_ name: String) -> Bool {
        name.wholeMatch(of: /[A-Za-z0-9_][A-Za-z0-9._+-]{0,63}/) != nil
    }

    private static var searchPath: [String] {
        (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
    }

    /// The directory of a macOS program with this name.
    private static func existingProgram(_ name: String, except directory: String) -> String? {
        (searchPath + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).first {
            $0 != directory && access("\($0)/\(name)", X_OK) == 0
        }
    }

    private static func quote(_ word: String) -> String {
        "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func quoteIfNeeded(_ word: String) -> String {
        word.wholeMatch(of: /[A-Za-z0-9_.,:=@%\/+-]+/) != nil ? word : quote(word)
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("bsdhop: \(message)\n".utf8))
        exit(1)
    }
}
