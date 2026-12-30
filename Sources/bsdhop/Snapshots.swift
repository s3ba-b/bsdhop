import Foundation

/// Copies of the whole machine, with all its systems. On APFS a copy takes no
/// time, and only the later changes take space.
struct Snapshots {
    private let image: String
    private var directory: String { image + ".snapshots" }

    private init() {
        guard let settings = Settings.load() else {
            Self.fail("no disk image is known yet; start the machine once: bsdhop start <disk-image.raw>")
        }
        image = settings.image
    }

    static func run(_ arguments: [String]) -> Never {
        let isConfirmed = arguments.contains("--yes")
        let words = arguments.filter { $0 != "--yes" }
        switch (words.first, words.count) {
        case ("create", 2) where !isConfirmed: Snapshots().create(words[1])
        case ("list", 1) where !isConfirmed: Snapshots().list()
        case ("restore", 2): Snapshots().restore(words[1], isConfirmed: isConfirmed)
        case ("remove", 2): Snapshots().remove(words[1], isConfirmed: isConfirmed)
        default: failWithUsage()
        }
    }

    static func exists(_ name: String) -> Bool { Snapshots().names.contains(name) }

    private func create(_ name: String) -> Never {
        // Letters and digits first, so that the name is never a path or an option.
        guard name.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]{0,63}/) != nil else {
            Self.fail("a name can contain only a-z, 0-9, dots, - and _, and starts with a letter or digit")
        }
        withStoppedMachine {
            let target = file(name)
            guard access(target, F_OK) != 0 else { Self.fail("the snapshot \(name) already exists") }
            guard mkdir(directory, 0o700) == 0 || errno == EEXIST else { Self.failWithError("cannot create \(directory)") }
            let partial = target + ".partial"
            clone(image, to: partial)
            // The list shows this time.
            utimes(partial, nil)
            clone(image + ".efivars", to: target + ".efivars")
            // The snapshot exists when this name does.
            guard rename(partial, target) == 0 else { Self.failWithError("cannot save \(target)") }
            print("saved the machine as \(name)")
            if !(Settings.load()?.additionalDisks ?? []).isEmpty {
                print("the disks from `bsdhop disk` are not in the snapshot")
            }
        }
    }

    private func list() -> Never {
        let names = names
        if names.isEmpty { print("no snapshots; make one with: bsdhop snapshot create <name>") }
        for name in names {
            print("\(name.padding(toLength: max(24, name.count), withPad: " ", startingAt: 0)) \(date(of: name))")
        }
        exit(0)
    }

    private func restore(_ name: String, isConfirmed: Bool) -> Never {
        check(name)
        if !isConfirmed {
            confirm(name, """
                This replaces the machine, with all its systems, by its state from \(date(of: name)).
                Everything that changed later is lost. To keep it, make a snapshot first.
                """, otherwise: "bsdhop snapshot restore --yes \(name)")
        }
        withStoppedMachine {
            let restored = image + ".restored"
            clone(file(name), to: restored)
            clone(file(name) + ".efivars", to: image + ".efivars")
            // Until this step, the machine is as before.
            guard rename(restored, image) == 0 else { Self.failWithError("cannot replace \(image)") }
            // Belongs to the replaced disk.
            unlink(image + ".before-grow")
            print("the machine is as it was in \(name)")
        }
    }

    private func remove(_ name: String, isConfirmed: Bool) -> Never {
        check(name)
        if !isConfirmed {
            confirm(name, "This deletes the snapshot \(name) from \(date(of: name)).",
                otherwise: "bsdhop snapshot remove --yes \(name)")
        }
        guard unlink(file(name)) == 0 else { Self.failWithError("cannot delete \(file(name))") }
        unlink(file(name) + ".efivars")
        // Works only if it is empty.
        rmdir(directory)
        print("removed the snapshot \(name)")
        exit(0)
    }

    private func file(_ name: String) -> String { "\(directory)/\(name).raw" }

    private var names: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? [])
            .filter { $0.hasSuffix(".raw") }.map { String($0.dropLast(4)) }
            .sorted { time(of: $0) < time(of: $1) }
    }

    /// Only names from the list are used, so a name cannot lead to another file.
    private func check(_ name: String) {
        guard names.contains(name) else {
            Self.fail("there is no snapshot \(name); see: bsdhop snapshot list")
        }
    }

    private func time(of name: String) -> Date {
        let values = try? FileManager.default.attributesOfItem(atPath: file(name))
        return values?[.modificationDate] as? Date ?? .distantPast
    }

    private func date(of name: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: time(of: name))
    }

    /// A running FreeBSD keeps a part of its files only in memory.
    private func withStoppedMachine(_ body: () -> Void) -> Never {
        let (lock, state) = StoppedMachine.lock(image)
        guard let lock else { Self.fail("the machine is \(state); stop it first with: bsdhop stop") }
        body()
        close(lock)
        exit(0)
    }

    /// Replaces an existing copy.
    private func clone(_ source: String, to target: String) {
        unlink(target)
        guard clonefile(source, target, 0) == 0 else {
            if errno == ENOTSUP { Self.fail("snapshots need a drive with the APFS file system") }
            Self.failWithError("cannot copy \(source)")
        }
    }

    private func confirm(_ name: String, _ question: String, otherwise command: String) {
        guard isatty(STDIN_FILENO) == 1 else { Self.fail("to do this without a question, use: \(command)") }
        print("\(question)\nType its name to confirm: ", terminator: "")
        fflush(stdout)
        guard readLine() == name else { Self.fail("nothing was changed") }
    }

    private static func failWithError(_ message: String) -> Never {
        fail("\(message): \(String(cString: strerror(errno)))")
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("bsdhop: \(message)\n".utf8))
        exit(1)
    }
}
