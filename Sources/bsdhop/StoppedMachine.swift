import Foundation

/// The answer to `bsdhop status` while no machine is running.
enum StoppedMachine {
    /// Makes sure that nobody starts the machine until the descriptor is closed. If
    /// that is not possible, returns nil and the state of the machine. The disk of a
    /// suspended machine must not change, because its memory would not fit any more.
    static func lock(_ image: String?) -> (descriptor: Int32?, state: String) {
        guard let lock = try? CommandSocket.lock() else { return (nil, "running") }
        guard let image, Suspension.exists(for: image) else { return (lock, "stopped") }
        close(lock)
        return (nil, "suspended")
    }

    static func describe() -> String {
        let isSuspended = Settings.load().map { Suspension.exists(for: $0.image) } ?? false
        var lines = ["state:    \(isSuspended ? "suspended" : "stopped")", "version:  \(version)"]
        if Setup.unfinishedDirectory != nil {
            lines.append("setup:    not finished; to go on, run: bsdhop setup")
        }
        if let settings = Settings.load() {
            lines.append("image:    \(settings.image)")
            lines.append("disk:     \(DiskImage.describe(settings.image) ?? "missing; is its drive connected?")")
            for line in Disks.describe(settings.additionalDisks) { lines.append("attached: \(line)") }
            if settings.usesGPU { lines.append("gpu:      used; see: bsdhop gpu") }
            // For the next start.
            if let cpus = settings.cpus { lines.append("cpus:     \(cpus)") }
            if let memory = settings.memory { lines.append("memory:   \(memory)") }
            if let limit = settings.stopAfter { lines.append("stops:    after \(limit) without use") }
            for line in Shares(settings.sharedDirectories).description { lines.append("share:    \(line)") }
            for port in settings.forward { lines.append("forward:  \(port)") }
        } else if Setup.unfinishedDirectory == nil {
            lines.append("image:    none; to download FreeBSD, run: bsdhop setup")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
