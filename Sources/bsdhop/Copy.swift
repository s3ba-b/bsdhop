import Foundation

/// Copies a file or directory between macOS and a system, without a shared
/// directory. tar on one side writes to tar on the other side.
enum Copy {
    /// Where a copy starts or ends. In a system, it is written as name:path, or
    /// as :path in the default system.
    private enum Place {
        case mac(String)
        case system(name: String, path: String)

        init(_ text: String) {
            // A file on macOS with a colon in its name can be written as ./a:b.
            guard let match = text.wholeMatch(of: /([a-z][a-z0-9_-]*)?:(.*)/.dotMatchesNewlines()) else {
                self = .mac(text)
                return
            }
            self = .system(name: match.1.map(String.init) ?? Systems.defaultName, path: String(match.2))
        }
    }

    /// Writes one file or directory to the output. Runs on both sides.
    private static let send = """
        path=$1; shift
        # With this variable, cd could print a path or choose another directory.
        unset CDPATH
        fail() { echo "bsdhop: $*" >&2; exit 1; }
        case $path in '~/'*) path=$HOME/${path#??} ;; '~' | '') path=$HOME ;; esac
        [ -e "$path" ] || fail "there is no $path"
        # Gives directories such as . and .. their real name.
        if [ -d "$path" ]; then path=$(cd -- "$path" && pwd) || exit 1; fi
        name=$(basename -- "$path")
        [ "$name" != / ] || fail "the whole system cannot be copied; use: bsdhop export"
        cd -- "$(dirname -- "$path")" || exit 1
        # ./ protects names that start with - or @.
        # In other formats, tar on macOS changes a letter such as ż to z and a dot.
        exec tar --format gnutar -cHf - "$@" -- "./$name"
        """

    /// Reads what `send` has written. An existing directory gets the copy inside.
    /// Until the copy is complete, it is in a directory with another name. Nothing
    /// is deleted here: after a failure, the user learns where the files are.
    private static let receive = """
        path=$1
        fail() { echo "bsdhop: $*" >&2; exit 1; }
        case $path in '~/'*) path=$HOME/${path#??} ;; '~' | '') path=$HOME ;; esac
        inside=
        if [ -d "$path" ]; then inside=yes parent=$path
        else
            case $path in */) fail "there is no directory $path" ;; esac
            parent=$(dirname -- "$path")
            [ -d "$parent" ] || fail "there is no directory $parent"
        fi
        case $parent in /*) ;; *) parent=./$parent ;; esac
        new=$(mktemp -d "$parent/.bsdhop-copy.XXXXXX") || exit 1
        # The files belong to the user who runs this.
        tar -C "$new" -xof - || {
            # Works only if nothing has arrived.
            rmdir "$new" 2>/dev/null || echo "bsdhop: the copy is not complete; its files are in $new" >&2
            exit 1
        }
        name=$(ls -A "$new")
        # The other side has already said why there is nothing.
        [ -n "$name" ] || { rmdir "$new"; exit 1; }
        if [ -n "$inside" ]; then target=$parent/$name; else target=$parent/$(basename -- "$path"); fi
        if [ -d "$target" ] || { [ -d "$new/$name" ] && [ -e "$target" ]; }; then
            fail "$target already exists; the new copy is in $new"
        fi
        mv -f "$new/$name" "$target" && rmdir "$new"
        """

    static func run(from source: String, to target: String, user: String) -> Never {
        switch (Place(source), Place(target)) {
        case (.mac(let path), .system(let name, let place)):
            upload(path, to: place, in: name, as: user)
        case (.system(let name, let place), .mac(let path)):
            download(place, from: name, as: user, to: path)
        case (.mac, .mac):
            fail("one of the two places has to be in a system, such as test:/tmp/file or :file")
        case (.system, .system):
            fail("copying between systems goes through macOS: copy to the Mac first")
        }
    }

    private static func upload(_ path: String, to place: String, in name: String, as user: String) -> Never {
        guard access(path, F_OK) == 0 else { fail("there is no \(path)") }
        // Attributes of macOS mean nothing in FreeBSD.
        let tar = Process()
        let pipe = Pipe()
        prepare(tar, send, [path, "--no-xattrs", "--no-mac-metadata", "--no-fflags", "--no-acls"])
        tar.standardOutput = pipe
        let errors = Pipe()
        tar.standardError = errors
        start(tar)
        // If FreeBSD refuses the copy, tar also complains that nobody reads it.
        Thread.detachNewThread {
            let noise = ["tar: Write error", "tar: Error exit delayed from previous errors."]
            while let line = readLine(from: errors.fileHandleForReading) {
                if !noise.contains(line) { FileHandle.standardError.write(Data((line + "\n").utf8)) }
            }
            errorsEnded.signal()
        }
        dup2(pipe.fileHandleForReading.fileDescriptor, STDIN_FILENO)
        close(pipe.fileHandleForReading.fileDescriptor)
        CommandClient.whenDone = { code in
            guard code == 0 else { return }
            tar.waitUntilExit()
            errorsEnded.wait()
            guard tar.terminationStatus == 0 else {
                fail("some files could not be read, so they are not in the copy")
            }
        }
        Systems.runScript(receive, [place], name: name, user: user)
    }

    private static let errorsEnded = DispatchSemaphore(value: 0)

    private static func readLine(from file: FileHandle) -> String? {
        var line = Data()
        while let byte = try? file.read(upToCount: 1), !byte.isEmpty {
            if byte.first == UInt8(ascii: "\n") { return String(decoding: line, as: UTF8.self) }
            line.append(byte)
        }
        return line.isEmpty ? nil : String(decoding: line, as: UTF8.self)
    }

    private static func download(_ place: String, from name: String, as user: String, to path: String) -> Never {
        // Before the start, because FreeBSD would only notice a broken connection.
        let parent = isDirectory(path) ? path : URL(fileURLWithPath: path).deletingLastPathComponent().path
        guard isDirectory(parent), isDirectory(path) || !path.hasSuffix("/") else {
            fail("there is no directory \(path.hasSuffix("/") ? path : parent)")
        }
        let tar = Process()
        let pipe = Pipe()
        prepare(tar, receive, [path])
        tar.standardInput = pipe
        start(tar)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
        close(pipe.fileHandleForWriting.fileDescriptor)
        // If tar ends early, writing should give an error and not end bsdhop.
        signal(SIGPIPE, SIG_IGN)
        CommandClient.whenDone = { code in
            if code == CommandClient.ownError {
                // A lost connection must not look like the end of the files.
                tar.terminate()
                FileHandle.standardError.write(Data(
                    "bsdhop: files that have arrived may be in a directory .bsdhop-copy.* beside the target\n".utf8))
                return
            }
            close(STDOUT_FILENO)
            tar.waitUntilExit()
            if code == 0, tar.terminationStatus != 0 { exit(1) }
        }
        Systems.runScript(
            send, [place, "--no-xattrs", "--no-fflags", "--no-acls"], name: name, user: user)
    }

    private static func isDirectory(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private static func prepare(_ process: Process, _ script: String, _ arguments: [String]) {
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "bsdhop"] + arguments
    }

    private static func start(_ process: Process) {
        do { try process.run() } catch { fail("cannot start tar: \(error.localizedDescription)") }
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("bsdhop: \(message)\n".utf8))
        exit(1)
    }
}
