import Foundation
import Virtualization

/// Builds the virtual machine that boots a FreeBSD raw disk image through EFI.
///
/// There are no USB devices (keyboard, pointer, storage) on purpose:
/// see "Conclusions for stage 1" in docs/plan.md.
func makeConfiguration(
    image: URL,
    share: URL?,
    console: (input: FileHandle, output: FileHandle),
    agent: (input: FileHandle, output: FileHandle)
) throws -> VZVirtualMachineConfiguration {
    let config = VZVirtualMachineConfiguration()
    config.platform = VZGenericPlatformConfiguration()
    config.cpuCount = 2
    config.memorySize = 2 * 1024 * 1024 * 1024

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
