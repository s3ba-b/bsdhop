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

    // The order matters: FreeBSD names the ports /dev/ttyV0.0 and /dev/ttyV1.0.
    config.serialPorts = [console, agent].map { port in
        let serial = VZVirtioConsoleDeviceSerialPortConfiguration()
        serial.attachment = VZFileHandleSerialPortAttachment(
            fileHandleForReading: port.input,
            fileHandleForWriting: port.output
        )
        return serial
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
