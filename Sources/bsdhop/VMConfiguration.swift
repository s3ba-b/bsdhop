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

/// What makes a machine the same one for macOS and for its network.
struct MachineIdentity: Codable {
    var platform = VZGenericMachineIdentifier().dataRepresentation
    var networkAddress = VZMACAddress.randomLocallyAdministered().string

    static let addressFile = CommandSocket.directory.appendingPathComponent("network-address")

    /// The same network address at each start. FreeBSD first asks for the IP address
    /// from the last time, and macOS does not answer a machine that it does not know.
    /// With a new address each time, that took 10 to 20 seconds.
    static func remembered() -> MachineIdentity {
        var identity = MachineIdentity()
        if let text = try? String(contentsOf: addressFile, encoding: .utf8),
            let address = VZMACAddress(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
            address.isUnicastAddress {
            identity.networkAddress = address.string
        } else {
            // Without the file, only the network is slower.
            try? CommandSocket.createDirectory()
            try? Data((identity.networkAddress + "\n").utf8).write(to: addressFile, options: .atomic)
        }
        return identity
    }
}

/// Builds the virtual machine that boots a FreeBSD raw disk image through EFI.
///
/// There are no USB devices (keyboard, pointer, storage) on purpose:
/// see "Conclusions for stage 1" in docs/plan.md.
func makeConfiguration(
    image: URL,
    disks: [String],
    identity: MachineIdentity,
    shares: Shares,
    resources: Resources,
    console: (input: FileHandle, output: FileHandle),
    agent: (input: FileHandle, output: FileHandle)
) throws -> VZVirtualMachineConfiguration {
    let config = VZVirtualMachineConfiguration()
    let platform = VZGenericPlatformConfiguration()
    if let identifier = VZGenericMachineIdentifier(dataRepresentation: identity.platform) {
        platform.machineIdentifier = identifier
    }
    config.platform = platform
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
    for path in disks {
        let attachment = try VZDiskImageStorageDeviceAttachment(url: URL(fileURLWithPath: path), readOnly: false)
        let device = VZVirtioBlockDeviceConfiguration(attachment: attachment)
        // FreeBSD shows the disk as /dev/diskid/DISK-<name>.
        device.blockDeviceIdentifier = Disks.name(of: path)
        config.storageDevices.append(device)
    }

    let network = VZVirtioNetworkDeviceConfiguration()
    network.attachment = VZNATNetworkDeviceAttachment()
    if let address = VZMACAddress(string: identity.networkAddress) { network.macAddress = address }
    config.networkDevices = [network]

    // FreeBSD names the ports in this order: /dev/ttyV0.0 to /dev/ttyV3.0.
    // It makes a console of every port of this kind. On a console, the kernel would
    // write its messages into the middle of the agent's data. But it has room for 4
    // consoles only: gdb, the first port, and two ports that lead nowhere. The agent's
    // port comes too late, and the agent checks that. Ports of the other kind
    // (VZVirtioConsoleDeviceConfiguration) disappear when a suspended machine goes on.
    let nowhere = (Pipe().fileHandleForReading, FileHandle(forWritingAtPath: "/dev/null")!)
    config.serialPorts = [console, nowhere, nowhere, agent].map { input, output in
        let port = VZVirtioConsoleDeviceSerialPortConfiguration()
        port.attachment = VZFileHandleSerialPortAttachment(
            fileHandleForReading: input, fileHandleForWriting: output)
        return port
    }

    // The boot loader needs a display, even though nothing shows it.
    let graphics = VZVirtioGraphicsDeviceConfiguration()
    graphics.scanouts = [
        VZVirtioGraphicsScanoutConfiguration(widthInPixels: 1280, heightInPixels: 800)
    ]
    config.graphicsDevices = [graphics]

    if let device = try shares.makeDevice() { config.directorySharingDevices = [device] }

    config.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]

    try config.validate()
    return config
}
