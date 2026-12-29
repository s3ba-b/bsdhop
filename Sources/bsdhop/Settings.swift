import Foundation

/// How the machine was started the last time. Lets bsdhop start it by itself.
struct Settings: Codable {
    var image: String
    var share: String?
    var forward: [String] = []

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

    /// The arguments for `bsdhop start`.
    var arguments: [String] {
        (share.map { ["--share", $0] } ?? []) + forward.flatMap { ["--forward", $0] } + [image]
    }
}
