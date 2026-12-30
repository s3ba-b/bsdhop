import Foundation

/// Deletes bsdhop. It deletes only files that it knows, so other files in the
/// same directories stay.
enum Uninstall {
    static func run(_ arguments: [String]) -> Never {
        let options = Set(arguments)
        guard options.count == arguments.count, options.isSubset(of: ["--all", "--yes"]) else { failWithUsage() }
        guard let installation = Installation.current else {
            fail("this bsdhop was not installed with install.sh, so it does not delete itself")
        }
        let withData = options.contains("--all")
        // Without its directory there is no machine, and lock() would create it.
        let home = CommandSocket.directory
        let settings = Settings.load()
        if exists(home.path) {
            let (lock, state) = StoppedMachine.lock(settings?.image)
            if lock == nil { fail("the machine is \(state); stop it first with: bsdhop stop") }
        }

        let data = withData ? dataFiles(settings) : []
        // Aliases do not work without the program, which is last, so that an
        // interrupted removal can be repeated.
        let program = Aliases.files(in: installation).map(\.path) + [installation.link.path, installation.directory.path]
        print("This deletes:")
        for path in data + program { print("  \(path)") }
        if withData {
            if !data.isEmpty { print("All FreeBSD systems and snapshots of the machine are in these files.") }
            for disk in settings?.additionalDisks ?? [] { print("The additional disk \(disk) stays.") }
            if let image = settings?.image, !exists(image) {
                print("There is no \(image). If its drive is not connected, the files there will stay.")
            }
        } else if let image = settings?.image ?? Setup.unfinishedDirectory?.path {
            print("FreeBSD with your systems stays in \(image). To delete it too: bsdhop uninstall --all")
        }
        if !options.contains("--yes") {
            guard isatty(STDIN_FILENO) == 1 else {
                fail("to do this without a question, add --yes; nothing was deleted")
            }
            print("Type yes to confirm: ", terminator: "")
            fflush(stdout)
            guard readLine() == "yes" else { fail("nothing was deleted") }
        }

        for path in data + program {
            do {
                try FileManager.default.removeItem(atPath: path)
            } catch {
                fail("cannot delete \(path): \(error.localizedDescription)")
            }
        }
        if withData, exists(home.path), rmdir(home.path) != 0 {
            print("\(home.path) stays, because it has other files")
        }
        print("bsdhop is deleted")
        reportPath(installation)
        exit(0)
    }

    /// All existing files with FreeBSD and with the state of bsdhop.
    private static func dataFiles(_ settings: Settings?) -> [String] {
        let home = CommandSocket.directory
        // The last image is not always the one that setup has created.
        var images = [home.appendingPathComponent("freebsd.raw").path]
        if let folder = Setup.unfinishedDirectory { images.append(folder.appendingPathComponent("freebsd.raw").path) }
        if let settings { images.append(settings.image) }

        var paths: [String] = []
        for image in images {
            paths += ["", ".efivars", ".snapshots", ".before-grow", ".restored", ".partial"].map { image + $0 }
            paths += Suspension.suffixes.map { image + $0 }
            let folder = URL(fileURLWithPath: image).deletingLastPathComponent()
            paths += Download.fileNames.map { folder.appendingPathComponent($0).path }
        }
        // The settings are the last ones, because they say where the image is.
        paths += [
            CommandSocket.path, Background.logFile, MachineIdentity.addressFile.path, home.appendingPathComponent("bsdhop.lock").path,
            // Written by the Finder.
            home.appendingPathComponent(".DS_Store").path,
            Setup.unfinishedFile.path, Settings.file.path,
        ]
        var seen = Set<String>()
        return paths.filter { exists($0) && seen.insert($0).inserted }
    }

    /// install.sh suggests a line for ~/.zprofile. Other programs may need it.
    private static func reportPath(_ installation: Installation) {
        let directory = installation.link.deletingLastPathComponent().path
        let profile = NSHomeDirectory() + "/.zprofile"
        guard let text = try? String(contentsOfFile: profile, encoding: .utf8), text.contains(directory) else { return }
        print("\(profile) still adds \(directory) to PATH. If you have no other programs there, delete that line.")
    }

    /// Also true for a link that leads nowhere.
    private static func exists(_ path: String) -> Bool {
        var state = stat()
        return lstat(path, &state) == 0
    }

    private static func fail(_ message: String) -> Never {
        fflush(stdout)
        FileHandle.standardError.write(Data("bsdhop: \(message)\n".utf8))
        exit(1)
    }
}
