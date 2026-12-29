import Foundation
import Virtualization

/// The macOS directories that FreeBSD can use. One directory is /mnt/mac itself.
/// Several are in it, each under its own name.
struct Shares {
    static let place = "/mnt/mac"
    /// Full paths, in the order in which the user gave them.
    private(set) var paths: [String] = []

    init(_ paths: [String] = []) { self.paths = paths }

    /// Returns what is wrong with the directory, or nil if it was added.
    mutating func add(_ path: String) -> String? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
              isDirectory.boolValue
        else { return "there is no directory \(path)" }
        let full = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.path
            .precomposedStringWithCanonicalMapping
        let name = Self.name(of: full)
        // The drive with macOS usually ignores the difference between a and A.
        if let other = paths.first(where: { Self.name(of: $0).lowercased() == name.lowercased() }) {
            return other == full
                ? "\(full) is given twice"
                : "\(other) and \(full) have the same name, so FreeBSD could not tell them apart"
        }
        paths.append(full)
        return nil
    }

    /// The device for the machine, or nil if nothing is shared.
    func makeDevice() throws -> VZVirtioFileSystemDeviceConfiguration? {
        guard !paths.isEmpty else { return nil }
        let device = VZVirtioFileSystemDeviceConfiguration(tag: "mac")
        let directories = paths.map {
            VZSharedDirectory(url: URL(fileURLWithPath: $0, isDirectory: true), readOnly: false)
        }
        if directories.count == 1 {
            device.share = VZSingleDirectoryShare(directory: directories[0])
        } else {
            let names = paths.map(Self.name)
            for name in names { try VZMultipleDirectoryShare.validateName(name) }
            device.share = VZMultipleDirectoryShare(
                directories: Dictionary(uniqueKeysWithValues: zip(names, directories)))
        }
        return device
    }

    /// Where a directory of macOS is in FreeBSD, or nil if it is not shared.
    func directory(for path: String) -> String? {
        guard let inner = Self.resolve(path) else { return nil }
        let matches = paths.compactMap { shared -> (outer: String, place: String)? in
            guard let outer = Self.resolve(shared),
                  inner == outer || outer == "/" || inner.hasPrefix(outer + "/")
            else { return nil }
            return (outer, location(of: shared))
        }
        // One shared directory can be inside another one.
        guard let best = matches.max(by: { $0.outer.count < $1.outer.count }) else { return nil }
        let rest = inner.dropFirst(best.outer.count)
        return best.place + (rest.isEmpty || rest.hasPrefix("/") ? "" : "/") + rest
    }

    /// Lines for `bsdhop status`.
    var description: [String] { paths.map { "\($0) is \(location(of: $0)) in FreeBSD" } }

    private func location(of path: String) -> String {
        paths.count == 1 ? Self.place : "\(Self.place)/\(Self.name(of: path))"
    }

    /// macOS may split a letter such as ż into z and a dot. For FreeBSD that is
    /// another name than the one people type.
    private static func name(of path: String) -> String {
        URL(fileURLWithPath: path).lastPathComponent.precomposedStringWithCanonicalMapping
    }

    /// The path without symbolic links.
    private static func resolve(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }
}
