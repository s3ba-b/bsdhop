import Foundation

/// Makes the disk of the machine larger: first the file on macOS, and then the
/// partition and the file system in FreeBSD.
enum DiskImage {
    static func grow(to size: ByteSize) -> Never {
        guard let settings = Settings.load() else {
            fail("no disk image is known yet; start the machine once: bsdhop start <disk-image.raw>")
        }
        let path = settings.image
        // Nobody can start the machine while the file changes.
        let (lock, machineState) = StoppedMachine.lock(path)
        guard let lock else { fail("the machine is \(machineState); stop it first with: bsdhop stop") }
        let image = open(path, O_RDWR)
        var state = stat()
        guard image >= 0, fstat(image, &state) == 0 else {
            fail("cannot open \(path): \(String(cString: strerror(errno)))")
        }
        let old = ByteSize(bytes: UInt64(state.st_size))
        // The same size is allowed, so that an interrupted change can be finished.
        guard size.bytes >= old.bytes else {
            fail("the disk already has \(old), and it cannot be made smaller")
        }
        let wanted = Int64(size.bytes) - Int64(state.st_blocks) * 512
        if let free = freeSpace(at: path), free < wanted {
            report("the drive has only \(free >> 30) GB free; when it is full, FreeBSD loses data")
        }

        let backup = path + ".before-grow"
        let hasBackup = makeBackup(of: path, at: backup)
        guard ftruncate(image, off_t(size.bytes)) == 0, fsync(image) == 0 else {
            fail("cannot change the size of \(path): \(String(cString: strerror(errno)))")
        }
        close(image)
        close(lock)

        CommandClient.whenDone = { code in
            guard code == 0 else {
                report("the disk was not changed completely; run the same command again")
                if hasBackup { report("the disk from before the change is in \(backup)") }
                return
            }
            if hasBackup { unlink(backup) }
        }
        Systems.call(["grow"])
    }

    /// The size of the disk, and the space that it takes on the Mac. Nil without a file.
    static func describe(_ path: String) -> String? {
        var state = stat()
        guard stat(path, &state) == 0 else { return nil }
        let taken = String(format: "%.1f GB", Double(state.st_blocks) * 512 / Double(1 << 30))
        return "\(ByteSize(bytes: UInt64(state.st_size))), takes \(taken) on the Mac"
    }

    /// The same file can have several paths, for example through a link.
    static func isSameFile(_ first: String, _ second: String) -> Bool {
        var (one, two) = (stat(), stat())
        return stat(first, &one) == 0 && stat(second, &two) == 0
            && one.st_dev == two.st_dev && one.st_ino == two.st_ino
    }

    /// A clone on APFS takes no time, and no space until the image changes.
    private static func makeBackup(of path: String, at backup: String) -> Bool {
        // The backup of an interrupted change is older, so it is the right one.
        if access(backup, F_OK) == 0 { return true }
        if clonefile(path, backup, 0) == 0 { return true }
        report("this drive cannot make an instant copy of the disk, so there is no backup")
        return false
    }

    private static func freeSpace(at path: String) -> Int64? {
        try? URL(fileURLWithPath: path)
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
    }

    private static func report(_ message: String) {
        FileHandle.standardError.write(Data("bsdhop: \(message)\n".utf8))
    }

    private static func fail(_ message: String) -> Never {
        report(message)
        exit(1)
    }
}
