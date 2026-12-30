import CryptoKit
import Foundation

/// A file of FreeBSD that bsdhop downloads and checks.
struct Download {
    /// The name on the server.
    let name: String
    /// The name on the Mac. It says that the file is from bsdhop, because the
    /// directory may also have files of the user.
    let file: String
    let title: String
    let url: String
    let sha256: String

    static let image = Download(
        name: "FreeBSD-16.0-CURRENT-arm64-aarch64-ufs-20261228-9c8d81a3524f-293284.raw.xz",
        file: "FreeBSD-16.0-CURRENT-arm64-aarch64-ufs-20261228-9c8d81a3524f-293284.raw.xz",
        title: "FreeBSD (600 MB)",
        url: "https://github.com/s3ba-b/bsdhop/releases/download/freebsd-image-20261228/",
        sha256: "13e0f04ea80b724eefff8058bd0486a00855ec639e14567527f748e2f953ad92")
    static let base = Download(
        name: "base.txz",
        file: "bsdhop-FreeBSD-15.2-base.txz",
        title: "FreeBSD 15.2 for a system (150 MB)",
        url: "https://download.freebsd.org/releases/arm64/aarch64/15.2-RELEASE/",
        sha256: "3728bedd87e5eb2d5c8c9c050603d4b1c1ba2407412f65c2a3334415f0a022c5")

    /// Everything that a download can leave in a directory.
    static let fileNames = [image, base].flatMap { [$0.file, $0.file + ".partial"] }

    /// Downloads the file, goes on with an interrupted download, and checks it.
    /// `command` is what the user can run after a failure.
    func fetch(to folder: URL, command: String) throws(Failure) -> URL {
        let target = folder.appendingPathComponent(file)
        if Self.checksum(of: target) == sha256 { return target }
        let partial = target.appendingPathExtension("partial")
        // The tests take the files from a local directory.
        let from = (ProcessInfo.processInfo.environment["BSDHOP_DOWNLOADS"] ?? url) + name
        FileHandle.standardError.write(Data("bsdhop: downloading \(title)\n".utf8))
        let progress = isatty(STDERR_FILENO) == 1 ? "--progress-bar" : "-sS"
        guard Program.run("/usr/bin/curl", [
            "-fL", progress, "--retry", "3", "-C", "-", "-o", partial.path, from,
        ]) == 0 else {
            throw Failure(message: "cannot download \(from); to go on, run: \(command)")
        }
        guard Self.checksum(of: partial) == sha256 else {
            unlink(partial.path)
            throw Failure(message: "the checksum of \(name) is wrong, so it was deleted; run again: \(command)")
        }
        guard rename(partial.path, target.path) == 0 else {
            throw Failure(message: "cannot save \(target.path): \(String(cString: strerror(errno)))")
        }
        return target
    }

    struct Failure: Error {
        let message: String
    }

    private static func checksum(of file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        var hash = SHA256()
        while let data = try? handle.read(upToCount: 1 << 20), !data.isEmpty { hash.update(data: data) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
