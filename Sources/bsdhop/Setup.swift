import Foundation

/// Prepares FreeBSD: downloads the disk image, installs the agent in it and
/// creates the first system. If an image exists already, only updates the agent
/// and the scripts in it. An interrupted setup goes on when it is run again.
enum Setup {
    private static let systemName = "freebsd"
    private static let diskSize = ByteSize(gigabytes: 20)
    /// What a new installation needs, with the files that are deleted at the end.
    private static let neededSpace: Int64 = 6 << 30
    /// Exists from the beginning of a new installation until its end, and holds
    /// the directory of the image. An interrupted setup can then go on without
    /// `--directory`, and an update does not create a system that was removed.
    static let unfinishedFile = CommandSocket.directory.appendingPathComponent("setup-unfinished")

    /// The directory of the image in an interrupted installation.
    static var unfinishedDirectory: URL? {
        (try? String(contentsOf: unfinishedFile, encoding: .utf8)).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static func run(directory: String?) -> Never {
        guard let files = Installation.files else {
            fail("the files for FreeBSD are missing; setup works only in an installed bsdhop, see README.md")
        }
        guard let lock = try? CommandSocket.lock() else {
            fail("the machine is running; stop it with: bsdhop stop; then run: bsdhop setup")
        }

        let known = Settings.load()
        let chosen = directory.map { URL(fileURLWithPath: $0, isDirectory: true) }
        let settings: Settings
        if let known, FileManager.default.fileExists(atPath: known.image) {
            // The command of the installation, repeated, is an update.
            if let chosen, !isSameFile(imagePath(in: chosen), known.image) {
                fail("FreeBSD is already in \(known.image); to update the files in it, run: bsdhop setup")
            }
            settings = known
            report("updating the files in \(known.image)")
        } else {
            // An image on a drive that is not connected should not be replaced.
            if let known, chosen == nil, unfinishedDirectory == nil {
                fail("""
                    there is no \(known.image); connect its drive, or create a new image with: \
                    bsdhop setup --directory <directory>
                    """)
            }
            let folder = chosen ?? unfinishedDirectory ?? CommandSocket.directory
            settings = Settings(image: imagePath(in: folder))
            createImage(at: settings.image, in: folder)
        }
        guard execute("/bin/sh", [
            files.appendingPathComponent("prepare-image.sh").path, settings.image,
            files.appendingPathComponent("guest").path,
        ]) else { fail("cannot copy files to the image") }
        close(lock)

        report("starting FreeBSD and installing the agent; this takes about 30 seconds")
        var messages = ""
        guard Background.launch(settings, installing: true, onMessage: { messages += $0 }) else {
            FileHandle.standardError.write(Data(messages.utf8))
            fail("the agent was not installed; the console of FreeBSD is in \(Background.logFile)")
        }
        guard unfinishedDirectory != nil else {
            report("the update is ready")
            exit(0)
        }
        // The image may be from an earlier installation, with its systems.
        if !hasSystems() { createSystem(in: URL(fileURLWithPath: settings.image).deletingLastPathComponent()) }
        unlink(unfinishedFile.path)
        report("ready; open a shell in FreeBSD with: bsdhop")
        exit(0)
    }

    private static func imagePath(in folder: URL) -> String { folder.appendingPathComponent("freebsd.raw").path }

    /// The same file can have several paths, for example through a link.
    private static func isSameFile(_ first: String, _ second: String) -> Bool {
        var (one, two) = (stat(), stat())
        return stat(first, &one) == 0 && stat(second, &two) == 0
            && one.st_dev == two.st_dev && one.st_ino == two.st_ino
    }

    private static func createImage(at path: String, in folder: URL) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(folder.path.utf8).write(to: unfinishedFile, options: .atomic)
        } catch {
            fail("cannot prepare \(folder.path): \(error.localizedDescription)")
        }
        // Left by an interrupted setup, which can go on from here.
        if FileManager.default.fileExists(atPath: path) { return }
        let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
        if let free, free < neededSpace {
            fail("bsdhop needs \(neededSpace >> 30) GB of free space, and the drive has \(free >> 30) GB")
        }
        let archive = fetch(.image, to: folder)
        report("unpacking FreeBSD")
        let partial = path + ".partial"
        guard unpack(archive.path, to: partial), rename(partial, path) == 0 else {
            unlink(partial)
            fail("cannot unpack \(archive.path): \(String(cString: strerror(errno)))")
        }
        unlink(archive.path)
    }

    private static func createSystem(in folder: URL) {
        let archive = fetch(.base, to: folder)
        guard bsdhop(["import", systemName, archive.path]) else {
            fail("cannot create the first system; to try again, run: bsdhop setup")
        }
        unlink(archive.path)
    }

    private static func hasSystems() -> Bool {
        bsdhop(["--system", "sh", "-c", "ls -d /usr/local/bsdhop/*/ >/dev/null 2>&1"])
    }

    private static func fetch(_ download: Download, to folder: URL) -> URL {
        do {
            return try download.fetch(to: folder, command: "bsdhop setup")
        } catch {
            fail(error.message)
        }
    }

    /// Unpacks the image. Empty parts take no space on the drive. FreeBSD makes
    /// its file system fill the disk at the first start.
    private static func unpack(_ archive: String, to path: String) -> Bool {
        let target = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        guard target >= 0 else { return false }
        defer { close(target) }
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gunzip")
        process.arguments = ["-c", archive]
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return false }
        let empty = Data(count: 1 << 16)
        var offset: off_t = 0
        while let data = try? pipe.fileHandleForReading.read(upToCount: empty.count), !data.isEmpty {
            if data != empty.prefix(data.count) {
                let written = data.withUnsafeBytes { pwrite(target, $0.baseAddress, $0.count, offset) }
                guard written == data.count else {
                    process.terminate()
                    return false
                }
            }
            offset += off_t(data.count)
        }
        process.waitUntilExit()
        return process.terminationStatus == 0
            && ftruncate(target, max(offset, off_t(diskSize.bytes))) == 0 && fsync(target) == 0
    }

    private static func bsdhop(_ arguments: [String]) -> Bool { Program.bsdhop(arguments) == 0 }

    private static func execute(_ program: String, _ arguments: [String]) -> Bool {
        Program.run(program, arguments) == 0
    }

    private static func report(_ message: String) {
        FileHandle.standardError.write(Data("bsdhop: \(message)\n".utf8))
    }

    private static func fail(_ message: String) -> Never {
        report(message)
        exit(1)
    }
}
