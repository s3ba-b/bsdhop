import Foundation

/// How the machine was started the last time. Lets bsdhop start it by itself.
struct Settings: Codable {
    var image: String
    /// Only in settings from before version 0.3.0, which knew one directory.
    var share: String?
    var shares: [String]?
    var forward: [String] = []
    /// Nil in settings from before these options existed.
    var cpus: Int?
    var memory: String?
    var stopAfter: String?
    var disks: [String]?
    /// True if the machine has the graphics device.
    var gpu: Bool?

    static let file = CommandSocket.directory.appendingPathComponent("settings.json")

    static func load() -> Settings? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Settings.self, from: data)
    }

    func save() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(self).write(to: Self.file, options: .atomic)
    }

    var sharedDirectories: [String] { shares ?? share.map { [$0] } ?? [] }

    var additionalDisks: [String] { disks ?? [] }

    var usesGPU: Bool { gpu ?? false }

    /// The arguments for `bsdhop start`.
    var arguments: [String] {
        var words = sharedDirectories.flatMap { ["--share", $0] } + forward.flatMap { ["--forward", $0] }
        if let cpus { words += ["--cpus", String(cpus)] }
        if let memory { words += ["--memory", memory] }
        if let stopAfter { words += ["--stop-after", stopAfter] }
        words += additionalDisks.flatMap { [Background.diskOption, $0] }
        if usesGPU { words.append(Background.gpuOption) }
        return words + [image]
    }
}
