import CryptoKit
import Foundation

/// Prepares FreeBSD: downloads the disk image, installs the agent in it and
/// creates the first system. If an image exists already, only updates the agent
/// and the scripts in it.
enum Setup {
    private struct Download {
        let name: String
        let url: String
        let sha256: String
    }

    private static let image = Download(
        name: "FreeBSD-16.0-CURRENT-arm64-aarch64-ufs-20261228-9c8d81a3524f-293284.raw.xz",
        url: "https://github.com/s3ba-b/bsdhop/releases/download/freebsd-image-20261228/",
        sha256: "13e0f04ea80b724eefff8058bd0486a00855ec639e14567527f748e2f953ad92")
    private static let base = Download(
        name: "base.txz",
        url: "https://download.freebsd.org/releases/arm64/aarch64/15.2-RELEASE/",
        sha256: "3728bedd87e5eb2d5c8c9c050603d4b1c1ba2407412f65c2a3334415f0a022c5")
    private static let systemName = "freebsd"
    private static let diskSize = ByteSize(gigabytes: 20)
    /// What a new installation needs, with the files that are deleted at the end.
    private static let neededSpace: Int64 = 6 << 30

    static func run(directory: String?) -> Never {
        // bin/bsdhop is often a link into the directory with the other files.
        let program = URL(fileURLWithPath: Bundle.main.executablePath ?? "").resolvingSymlinksInPath()
        let files = program.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("share")
        guard FileManager.default.fileExists(atPath: files.appendingPathComponent("guest/bsdhop-agent").path)
        else {
            fail("the files for FreeBSD are missing; setup works only in an installed bsdhop, see README.md")
        }
        guard let lock = try? CommandSocket.lock() else {
            fail("the machine is running; stop it with: bsdhop stop; then run: bsdhop setup")
        }

        let known = Settings.load()
        var settings: Settings
        var isNew = false
        if let known, FileManager.default.fileExists(atPath: known.image) {
            if directory != nil { fail("there is an image already: \(known.image)") }
            settings = known
            report("updating the files in \(known.image)")
        } else {
            // An image on a drive that is not connected should not be replaced.
            if let known, directory == nil {
                fail("""
                    there is no \(known.image); connect its drive, or create a new image with: \
                    bsdhop setup --directory <directory>
                    """)
            }
            let folder = directory.map { URL(fileURLWithPath: $0, isDirectory: true) }
                ?? CommandSocket.directory
            settings = Settings(image: folder.appendingPathComponent("freebsd.raw").path)
            isNew = true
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
        guard isNew || !hasSystems() else {
            report("the update is ready")
            exit(0)
        }
        createSystem(in: URL(fileURLWithPath: settings.image).deletingLastPathComponent())
        report("ready; open a shell in FreeBSD with: bsdhop")
        exit(0)
    }

    private static func createImage(at path: String, in folder: URL) {
        // Left by an interrupted setup, which can go on from here.
        if FileManager.default.fileExists(atPath: path) { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            fail("cannot create \(folder.path): \(error.localizedDescription)")
        }
        let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
        if let free, free < neededSpace {
            fail("bsdhop needs \(neededSpace >> 30) GB of free space, and the drive has \(free >> 30) GB")
        }
        let archive = fetch(image, "FreeBSD (600 MB)", to: folder)
        report("unpacking FreeBSD")
        let partial = path + ".partial"
        guard unpack(archive.path, to: partial), rename(partial, path) == 0 else {
            unlink(partial)
            fail("cannot unpack \(archive.path): \(String(cString: strerror(errno)))")
        }
        unlink(archive.path)
    }

    private static func createSystem(in folder: URL) {
        let archive = fetch(base, "the first system, FreeBSD 15.2 (150 MB)", to: folder)
        guard bsdhop(["import", systemName, archive.path]) else {
            fail("cannot create the first system; to try again, run: bsdhop setup")
        }
        unlink(archive.path)
    }

    private static func hasSystems() -> Bool {
        bsdhop(["--system", "sh", "-c", "ls -d /usr/local/bsdhop/*/ >/dev/null 2>&1"])
    }

    /// Downloads a file, goes on with an interrupted download, and checks it.
    private static func fetch(_ download: Download, _ title: String, to folder: URL) -> URL {
        let file = folder.appendingPathComponent(download.name)
        if checksum(of: file) == download.sha256 { return file }
        let partial = file.appendingPathExtension("partial")
        // The tests take the files from a local directory.
        let from = ProcessInfo.processInfo.environment["BSDHOP_DOWNLOADS"] ?? download.url
        report("downloading \(title)")
        let progress = isatty(STDERR_FILENO) == 1 ? "--progress-bar" : "-sS"
        guard execute("/usr/bin/curl", [
            "-fL", progress, "--retry", "3", "-C", "-", "-o", partial.path, from + download.name,
        ]) else {
            fail("cannot download \(from + download.name); to go on, run: bsdhop setup")
        }
        guard checksum(of: partial) == download.sha256 else {
            unlink(partial.path)
            fail("the checksum of \(download.name) is wrong, so it was deleted; run again: bsdhop setup")
        }
        guard rename(partial.path, file.path) == 0 else {
            fail("cannot save \(file.path): \(String(cString: strerror(errno)))")
        }
        return file
    }

    private static func checksum(of file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        var hash = SHA256()
        while let data = try? handle.read(upToCount: 1 << 20), !data.isEmpty { hash.update(data: data) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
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

    private static func bsdhop(_ arguments: [String]) -> Bool {
        execute(Bundle.main.executablePath ?? "", arguments)
    }

    private static func execute(_ program: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    private static func report(_ message: String) {
        FileHandle.standardError.write(Data("bsdhop: \(message)\n".utf8))
    }

    private static func fail(_ message: String) -> Never {
        report(message)
        exit(1)
    }
}
