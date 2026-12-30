import Foundation

/// The answer to `bsdhop status` while no machine is running.
enum StoppedMachine {
    static func describe() -> String {
        var lines = ["state:    stopped", "version:  \(version)"]
        if Setup.unfinishedDirectory != nil {
            lines.append("setup:    not finished; to go on, run: bsdhop setup")
        }
        if let settings = Settings.load() {
            lines.append("image:    \(settings.image)")
            lines.append("disk:     \(DiskImage.describe(settings.image) ?? "missing; is its drive connected?")")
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
