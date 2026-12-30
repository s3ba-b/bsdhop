import Foundation

/// The Unix socket between `bsdhop start` and `bsdhop <command>`.
enum CommandSocket {
    /// The tests set BSDHOP_HOME, so that they do not touch the user's machine.
    static let directory = ProcessInfo.processInfo.environment["BSDHOP_HOME"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("bsdhop")
    static let path = directory.appendingPathComponent("bsdhop.sock").path

    /// Connects to a running `bsdhop start`, or returns nil if there is none.
    static func connect() -> Int32? {
        withSocket { Darwin.connect($0, $1, $2) }
    }

    static var isMachineRunning: Bool {
        guard let socket = connect() else { return false }
        close(socket)
        return true
    }

    /// Only the current user can open the directory.
    static func createDirectory() throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        guard chmod(directory.path, 0o700) == 0 else { throw currentError() }
    }

    /// Makes sure that no machine starts until the descriptor is closed. Fails
    /// with EWOULDBLOCK if one is running.
    static func lock() throws -> Int32 {
        try createDirectory()
        let lock = open(
            directory.appendingPathComponent("bsdhop.lock").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw currentError() }
        return lock
    }

    /// Creates the socket. Fails with EWOULDBLOCK if another machine is running.
    static func listen() throws -> Int32 {
        // The lock lasts as long as this process. The descriptor stays open on purpose.
        _ = try lock()
        unlink(path)
        guard let descriptor = withSocket({ Darwin.bind($0, $1, $2) }) else { throw currentError() }
        guard Darwin.listen(descriptor, 16) == 0 else { throw currentError() }
        return descriptor
    }

    static func currentError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    private static func withSocket(
        _ body: (Int32, UnsafePointer<sockaddr>, socklen_t) -> Int32
    ) -> Int32? {
        var address = sockaddr_un()
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else {
            errno = ENAMETOOLONG
            return nil
        }
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }

        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        // A lost connection should be an error, not a signal that ends the program.
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout.size(ofValue: on)))
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            let error = errno
            close(descriptor)
            errno = error
            return nil
        }
        return descriptor
    }
}
