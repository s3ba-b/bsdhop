import Foundation
import Virtualization

/// The number of processors and the amount of memory of the machine.
struct Resources {
    var cpus = 2
    var memory = ByteSize(gigabytes: 2)

    /// Explains what is wrong with the values, or returns nil if they are right.
    var problem: String? {
        typealias Limits = VZVirtualMachineConfiguration
        let processors = Limits.minimumAllowedCPUCount...min(
            Limits.maximumAllowedCPUCount, ProcessInfo.processInfo.processorCount)
        guard processors.contains(cpus) else {
            return "--cpus has to be from \(processors.lowerBound) to \(processors.upperBound) on this Mac"
        }
        // FreeBSD needs more than the framework does.
        let least = ByteSize(bytes: 512 << 20)
        let most = ByteSize(bytes: min(
            Limits.maximumAllowedMemorySize, ProcessInfo.processInfo.physicalMemory))
        guard memory.bytes >= least.bytes, memory.bytes <= most.bytes else {
            return "--memory has to be from \(least) to \(most) on this Mac"
        }
        return nil
    }
}

/// Builds the virtual machine that boots a FreeBSD raw disk image through EFI.
///
/// There are no USB devices (keyboard, pointer, storage) on purpose:
/// see "Conclusions for stage 1" in docs/plan.md.
func makeConfiguration(
    image: URL,
    share: URL?,
    resources: Resources,
    console: (input: FileHandle, output: FileHandle),
    agent: (input: FileHandle, output: FileHandle)
) throws -> VZVirtualMachineConfiguration {
    let config = VZVirtualMachineConfiguration()
    config.platform = VZGenericPlatformConfiguration()
    config.cpuCount = resources.cpus
    config.memorySize = resources.memory.bytes

    // EFI settings are kept in a file next to the disk image.
    let variables = image.appendingPathExtension("efivars")
    let bootLoader = VZEFIBootLoader()
    bootLoader.variableStore = FileManager.default.fileExists(atPath: variables.path)
        ? VZEFIVariableStore(url: variables)
        : try VZEFIVariableStore(creatingVariableStoreAt: variables)
    config.bootLoader = bootLoader

    let disk = try VZDiskImageStorageDeviceAttachment(url: image, readOnly: false)
    config.storageDevices = [VZVirtioBlockDeviceConfiguration(attachment: disk)]

    let network = VZVirtioNetworkDeviceConfiguration()
    network.attachment = VZNATNetworkDeviceAttachment()
    config.networkDevices = [network]

    // FreeBSD names the ports in this order: /dev/ttyV0.0 and /dev/ttyV1.0.
    // Only the first one is a console. On a console, the kernel would write its
    // messages into the middle of the agent's data.
    config.consoleDevices = [(console, true), (agent, false)].map { port, isConsole in
        let configuration = VZVirtioConsolePortConfiguration()
        configuration.isConsole = isConsole
        configuration.attachment = VZFileHandleSerialPortAttachment(
            fileHandleForReading: port.input,
            fileHandleForWriting: port.output
        )
        let device = VZVirtioConsoleDeviceConfiguration()
        device.ports[0] = configuration
        return device
    }

    // The boot loader needs a display, even though nothing shows it.
    let graphics = VZVirtioGraphicsDeviceConfiguration()
    graphics.scanouts = [
        VZVirtioGraphicsScanoutConfiguration(widthInPixels: 1280, heightInPixels: 800)
    ]
    config.graphicsDevices = [graphics]

    if let share {
        let device = VZVirtioFileSystemDeviceConfiguration(tag: "mac")
        device.share = VZSingleDirectoryShare(
            directory: VZSharedDirectory(url: share, readOnly: false))
        config.directorySharingDevices = [device]
    }

    config.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]

    try config.validate()
    return config
}
