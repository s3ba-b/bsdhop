import Foundation
import Virtualization

/// `bsdhop gpu`: gives the graphics processor of the Mac to one system.
///
/// The settings hold whether the machine has the graphics device. FreeBSD holds the
/// name of the system, so it disappears together with the system.
enum Graphics {
    static func run(_ arguments: [String]) -> Never {
        switch (arguments.first, arguments.count) {
        case (nil, _): describe()
        case ("--off", 1): turnOff()
        case (let name?, 1) where !name.hasPrefix("-"): give(to: name)
        default: failWithUsage()
        }
    }

    /// Adds the device to a machine that is about to start. Returns the name of the
    /// graphics processor, or what went wrong.
    static func add(to configuration: VZVirtualMachineConfiguration) -> (processor: String?, problem: String?) {
        guard #available(macOS 27, *) else { return (nil, "it needs macOS 27 or later") }
        do {
            return (try GraphicsDevice.add(to: configuration), nil)
        } catch {
            // The machine is more important than the GPU.
            configuration.customVirtioDevices = []
            return (nil, (error as? GraphicsLibrary.Failure)?.message ?? error.localizedDescription)
        }
    }

    private static func describe() -> Never {
        guard settings.usesGPU else {
            print("no system has the GPU; give it to one with: bsdhop gpu <name>")
            exit(0)
        }
        Systems.call(["gpu"])
    }

    private static func give(to name: String) -> Never {
        guard #available(macOS 27, *) else { fail("the GPU needs macOS 27 or later") }
        guard FileManager.default.fileExists(atPath: GraphicsLibrary.file.path) else {
            fail("there is no \(GraphicsLibrary.file.path); if you build bsdhop yourself, run: scripts/build-gpu-library.sh")
        }
        if !settings.usesGPU {
            change { $0.gpu = true }
            CommandClient.whenDone = { code in
                guard code != 0 else { return }
                report("the machine has a graphics card now; to remove it: bsdhop stop; bsdhop gpu --off")
            }
        }
        Systems.call(["set-gpu", name])
    }

    private static func turnOff() -> Never {
        if settings.usesGPU { change { $0.gpu = nil } }
        print("no system has the GPU any more")
        exit(0)
    }

    /// A running machine cannot get the device, or lose it.
    private static func change(_ body: (inout Settings) -> Void) {
        var settings = settings
        let (lock, state) = StoppedMachine.lock(settings.image)
        guard let lock else { fail("the machine is \(state); stop it first with: bsdhop stop") }
        body(&settings)
        do { try settings.save() } catch { fail("cannot save the settings: \(error.localizedDescription)") }
        close(lock)
    }

    private static var settings: Settings {
        guard let settings = Settings.load() else {
            fail("there is no FreeBSD yet; to download it, run: bsdhop setup")
        }
        return settings
    }

    private static func report(_ message: String) {
        FileHandle.standardError.write(Data("bsdhop: \(message)\n".utf8))
    }

    private static func fail(_ message: String) -> Never {
        report(message)
        exit(1)
    }
}
