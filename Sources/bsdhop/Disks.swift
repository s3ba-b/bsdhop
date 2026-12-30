import Foundation

/// Additional disks of the machine. Each is a file on macOS, and /mnt/disks/<name>
/// in FreeBSD and in all systems. The name is the one of the file, without its ending.
enum Disks {
    static let place = "/mnt/disks"

    static func run(_ arguments: [String]) -> Never {
        switch (arguments.first, arguments.count) {
        case (nil, _): list()
        case ("create", 3):
            guard let size = ByteSize(arguments[2]) else { fail("the disk needs a size, such as 20G") }
            create(fullPath(arguments[1]), size: size)
        case ("add", 2): add(fullPath(arguments[1]))
        case ("remove", 2): remove(arguments[1])
        default: failWithUsage()
        }
    }

    /// Lines for `bsdhop status`.
    static func describe(_ paths: [String], unusable: Set<String> = []) -> [String] {
        paths.map { path in
            "\(path) is \(unusable.contains(path) ? "not mounted" : "\(place)/\(name(of: path)) in FreeBSD"), "
                + (DiskImage.describe(path) ?? "missing")
        }
    }

    /// Explains why the machine cannot start, or returns nil.
    static func problem(with paths: [String]) -> String? {
        guard let missing = paths.first(where: { access($0, F_OK) != 0 }) else { return nil }
        return """
            there is no \(missing); connect its drive, or start without this disk after: \
            bsdhop disk remove \(name(of: missing))
            """
    }

    static func name(of path: String) -> String {
        URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }

    private static func fullPath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path
    }

    private static func list() -> Never {
        let disks = settings.additionalDisks
        if disks.isEmpty { print("no additional disks; make one with: bsdhop disk create <file> <size>") }
        for line in describe(disks) { print(line) }
        exit(0)
    }

    private static func create(_ path: String, size: ByteSize) -> Never {
        guard size.bytes >= 64 << 20 else { fail("the smallest disk has 64M") }
        change { settings in
            check(path, in: settings)
            // Never replaces a file.
            let file = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
            guard file >= 0 else { failWithError("cannot create \(path)") }
            guard ftruncate(file, off_t(size.bytes)) == 0, fsync(file) == 0 else {
                let error = errno
                unlink(path)
                errno = error
                failWithError("cannot give \(path) the size \(size)")
            }
            close(file)
            settings.disks = settings.additionalDisks + [path]
        }
        // The machine starts with an empty disk, which is not worth a warning.
        CommandClient.hidesWarnings = true
        CommandClient.whenDone = { code in
            guard code != 0 else { return }
            report("the disk is not ready; to start again: bsdhop stop; bsdhop disk remove \(name(of: path)); and delete \(path)")
        }
        Systems.call(["create-disk", name(of: path), String(getuid())])
    }

    private static func add(_ path: String) -> Never {
        change { settings in
            check(path, in: settings)
            var state = stat()
            guard stat(path, &state) == 0 else { failWithError("cannot open \(path)") }
            guard state.st_mode & S_IFMT == S_IFREG, state.st_size > 0, state.st_size % 512 == 0 else {
                fail("\(path) is not a disk image")
            }
            settings.disks = settings.additionalDisks + [path]
        }
        Systems.call(["check-disk", name(of: path)])
    }

    private static func remove(_ name: String) -> Never {
        let known = settings
        guard let path = known.additionalDisks.first(where: { Self.name(of: $0) == name }) else {
            fail("there is no disk \(name); see: bsdhop disk")
        }
        // A suspended machine needs all its disks. If one is gone for good, the
        // machine could otherwise neither go on nor stop.
        if Suspension.exists(for: known.image), access(path, F_OK) != 0 {
            guard let lock = try? CommandSocket.lock() else { fail("the machine is starting; try again") }
            do { try Suspension.discard(for: known.image) } catch {
                fail("cannot delete the saved memory of the machine: \(error.localizedDescription)")
            }
            close(lock)
            report("the machine was suspended with this disk, so its programs cannot go on; it will start again")
        }
        change { settings in settings.disks = settings.additionalDisks.filter { $0 != path } }
        print("the machine does not use \(name) any more; its file stays in \(path)")
        exit(0)
    }

    /// Stops the program if the disk cannot be added.
    private static func check(_ path: String, in settings: Settings) {
        // FreeBSD gets the name from the disk, which has room for 20 characters.
        let name = name(of: path)
        guard name.wholeMatch(of: /[a-z0-9][a-z0-9_-]{0,19}/) != nil else {
            fail("the name of the file, without its ending, can contain only a-z, 0-9, - and _, at most 20 characters")
        }
        if settings.additionalDisks.contains(where: { Self.name(of: $0) == name }) {
            fail("there is already a disk \(name)")
        }
        let isImage = DiskImage.isSameFile(path, settings.image)
        if isImage || settings.additionalDisks.contains(where: { DiskImage.isSameFile($0, path) }) {
            fail("the machine already uses \(path)")
        }
    }

    /// The disks of a running machine cannot change.
    private static func change(_ body: (inout Settings) -> Void) {
        var settings = settings
        let (lock, state) = StoppedMachine.lock(settings.image)
        guard let lock else { fail("the machine is \(state); stop it first with: bsdhop stop") }
        body(&settings)
        do { try settings.save() } catch { fail("cannot save the settings: \(error.localizedDescription)") }
        close(lock)
    }

    private static var settings: Settings {
        guard let settings = Settings.load() else {
            fail("there is no FreeBSD yet; to download it, run: bsdhop setup")
        }
        return settings
    }

    private static func failWithError(_ message: String) -> Never {
        fail("\(message): \(String(cString: strerror(errno)))")
    }

    private static func report(_ message: String) {
        FileHandle.standardError.write(Data("bsdhop: \(message)\n".utf8))
    }

    private static func fail(_ message: String) -> Never {
        report(message)
        exit(1)
    }
}
