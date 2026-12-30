import CoreGraphics
import Foundation

/// A suspended machine: its memory in a file next to the disk image. The next
/// start goes on from there.
///
/// The memory fits only the disks as they were at that moment, so it is used once,
/// and only if no disk has changed.
struct Suspension: Codable {
    /// How the machine was started.
    var settings: Settings
    /// macOS restores the memory only into a machine with the same identity.
    var identity: MachineIdentity
    /// Programs that did not end may still use the numbers up to this one.
    var lastStream: UInt32
    var disks: [String: DiskState]

    /// Tells whether anybody has changed a disk image.
    struct DiskState: Codable, Equatable {
        var size: Int64
        var inode: UInt64
        var seconds: Int
        var nanoseconds: Int

        init?(_ path: String) {
            var state = stat()
            guard stat(path, &state) == 0 else { return nil }
            size = state.st_size
            inode = state.st_ino
            seconds = state.st_mtimespec.tv_sec
            nanoseconds = state.st_mtimespec.tv_nsec
        }
    }

    /// All files that can be next to the image. The machine is suspended if the
    /// first one exists.
    static let suffixes = [".suspended.json", ".suspended", ".suspended.partial"]

    static func exists(for image: String) -> Bool { access(image + suffixes[0], F_OK) == 0 }
    static func memory(for image: String) -> URL { URL(fileURLWithPath: image + suffixes[1]) }
    static func partial(for image: String) -> URL { URL(fileURLWithPath: image + suffixes[2]) }

    /// Nil if the machine is not suspended, or if the file cannot be read.
    static func load(for image: String) -> Suspension? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: image + suffixes[0])) else { return nil }
        return try? JSONDecoder().decode(Suspension.self, from: data)
    }

    /// Called when the machine has stopped, with its memory in `partial`.
    func save() throws {
        let image = settings.image
        let memory = open(Self.partial(for: image).path, O_RDONLY)
        guard memory >= 0 else { throw CommandSocket.currentError() }
        defer { close(memory) }
        guard fsync(memory) == 0, rename(Self.partial(for: image).path, Self.memory(for: image).path) == 0 else {
            throw CommandSocket.currentError()
        }
        try JSONEncoder().encode(self).write(
            to: URL(fileURLWithPath: image + Self.suffixes[0]), options: .atomic)
    }

    /// Deletes the saved memory. The first file goes first, so an interruption
    /// never leaves a memory that would be used later.
    static func discard(for image: String) throws {
        for suffix in suffixes where unlink(image + suffix) != 0 && errno != ENOENT {
            throw CommandSocket.currentError()
        }
    }

    /// Also true if nobody is logged in on the screen, for example over SSH.
    static var isScreenLocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return true }
        return session["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    var hasSameDisks: Bool { disks.allSatisfy { DiskState($0.key) == $0.value } }
}
