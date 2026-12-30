import Foundation
import Virtualization

/// A virtio graphics device with 3D commands ("virgl"). It passes the commands from
/// FreeBSD to the graphics library. Nothing shows the picture of its screen.
///
/// The commands come from programs in a system, which may be wrong or hostile. All
/// sizes and numbers are therefore checked before they are used. The numbers of
/// commands and the order of their fields are from the virtio specification, 5.7.
@available(macOS 27, *)
final class GraphicsDevice: NSObject, @unchecked Sendable {
    /// Kept here, because the framework does not keep it.
    nonisolated(unsafe) private static var current: GraphicsDevice?

    private let library: GraphicsLibrary
    private let queue = DispatchQueue(label: "gpu")
    /// The memory of FreeBSD that belongs to a resource. It must stay mapped until
    /// the library does not use it any more.
    private var memory: [UInt32: [VZGuestMemoryMapping]] = [:]
    fileprivate weak var device: VZCustomVirtioDevice?
    private let reply = UnsafeMutableRawBufferPointer.allocate(byteCount: 4096, alignment: 8)

    private init(_ library: GraphicsLibrary) { self.library = library }

    static func add(to configuration: VZVirtualMachineConfiguration) throws -> String {
        let device = GraphicsDevice(try GraphicsLibrary())
        let description = VZCustomVirtioDeviceConfiguration()
        description.deviceID = 16
        description.pciClassID = 3
        // Not a VGA card, so the boot loader does not use it.
        description.pciSubclassID = 0x80
        description.virtioQueueCount = 2
        // VIRTIO_GPU_F_VIRGL
        description.optionalFeatures.subset0 |= 1
        // No events, one screen, two sets of capabilities.
        let fields: [UInt32] = [0, 0, 1, 2]
        description.deviceSpecificConfiguration = VZVirtioDeviceSpecificConfiguration(
            configurationData: fields.withUnsafeBytes { Data($0) })
        description.provider = VZCustomVirtioDeviceDelegateProvider(deviceQueue: device.queue, delegate: device)
        configuration.customVirtioDevices = [description]
        try configuration.validate()
        current = device
        return device.library.processor
    }

    // MARK: Commands

    private enum Command: UInt32 {
        case displayInfo = 0x100, createPicture, deleteResource, setScreen, flush, writePicture
        case attachMemory, detachMemory, capabilityInfo, capabilities
        case createContext = 0x200, destroyContext, attachResource, detachResource, createResource
        case write, read, submit
        case updateCursor = 0x300, moveCursor

        /// How many bytes the command has at least, with the header.
        var size: Int {
            switch self {
            case .displayInfo, .destroyContext, .updateCursor, .moveCursor: 24
            case .deleteResource, .attachMemory, .detachMemory, .capabilityInfo, .capabilities,
                .attachResource, .detachResource, .submit: 32
            case .createPicture: 40
            case .setScreen, .flush: 48
            case .writePicture: 56
            case .createResource, .write, .read: 72
            case .createContext: 96
            }
        }
    }

    private enum Answer {
        static let done: UInt32 = 0x1100, displayInfo: UInt32 = 0x1101
        static let capabilityInfo: UInt32 = 0x1102, capabilities: UInt32 = 0x1103
        static let failed: UInt32 = 0x1200
    }

    private static let headerSize = 24
    /// Commands for the library come in one piece. FreeBSD sends much shorter ones.
    private static let largestRequest = 64 << 20

    private func handle(_ element: VZVirtioQueueElement) {
        defer { element.returnToQueue() }
        let size = element.readBuffersByteCount
        // How much FreeBSD can take. Nothing is longer than the buffer.
        let room = min(element.writeBuffersByteCount, reply.count)
        guard size >= Self.headerSize, room >= Self.headerSize else { return }
        let isTooLong = size > Self.largestRequest
        let taken = isTooLong ? Self.headerSize : size
        // The library needs whole words, at an address that fits them.
        let request = UnsafeMutableRawBufferPointer.allocate(byteCount: (taken + 7) & ~7, alignment: 8)
        defer { request.deallocate() }
        request.initializeMemory(as: UInt8.self, repeating: 0)
        guard (try? element.readBytes(intoBuffer: request.baseAddress!, exactLength: taken)) != nil else { return }
        let used = library.run { answer(request.baseAddress!, size: isTooLong ? 0 : size, room: room) }
        try? element.writeBuffer(reply.baseAddress!, exactLength: used)
    }

    /// Fills `reply` and returns how much of it is used. Runs on the thread of OpenGL.
    private func answer(_ request: UnsafeMutableRawPointer, size: Int, room: Int) -> Int {
        reply.initializeMemory(as: UInt8.self, repeating: 0)
        let result = perform(request, size: size, room: room)
        let header = request.assumingMemoryBound(to: UInt32.self)
        let answer = reply.baseAddress!.assumingMemoryBound(to: UInt32.self)
        answer[0] = result?.kind ?? Answer.failed
        if header[1] & 1 != 0 {
            // A fence: the answer means that everything before it is done.
            library.finish()
            (answer[1], answer[2], answer[3]) = (1, header[2], header[3])
        }
        answer[4] = header[4]
        return result?.size ?? Self.headerSize
    }

    /// Returns nil if the command is wrong or has failed.
    private func perform(_ request: UnsafeMutableRawPointer, size: Int, room: Int) -> (kind: UInt32, size: Int)? {
        let header = request.assumingMemoryBound(to: UInt32.self)
        guard let command = Command(rawValue: header[0]), size >= command.size else { return nil }
        let context = header[4]
        let fields = header + Self.headerSize / 4
        let answer = reply.baseAddress!.assumingMemoryBound(to: UInt32.self) + Self.headerSize / 4
        let done = (kind: Answer.done, size: Self.headerSize)
        /// The library takes the numbers of resources and contexts as signed ones.
        func signed(_ number: UInt32) -> Int32 { Int32(bitPattern: number) }
        func offset(at index: Int) -> UInt64 {
            UnsafeRawPointer(fields + index).loadUnaligned(as: UInt64.self)
        }

        switch command {
        case .displayInfo:
            // 16 screens with 6 numbers each. Only the first one exists.
            let length = Self.headerSize + 16 * 24
            guard room >= length else { return nil }
            (answer[2], answer[3], answer[4]) = (1024, 768, 1)
            return (Answer.displayInfo, length)
        case .setScreen, .flush, .updateCursor, .moveCursor:
            return done
        case .createPicture:
            // Resource, target (2D), format, use (render target), then the size.
            var arguments = [fields[0], 2, fields[1], 2, fields[2], fields[3], 1, 1, 0, 0, 1]
            return library.createResource(&arguments, nil, 0) == 0 ? done : nil
        case .createResource:
            var arguments = (0..<11).map { fields[$0] }
            return library.createResource(&arguments, nil, 0) == 0 ? done : nil
        case .deleteResource:
            detachMemory(of: fields[0])
            library.deleteResource(fields[0])
            return done
        case .attachMemory:
            return attachMemory(to: fields[0], count: Int(fields[1]), entries: fields + 2,
                space: size - command.size) ? done : nil
        case .detachMemory:
            detachMemory(of: fields[0])
            return done
        case .writePicture:
            var box = [fields[0], fields[1], 0, fields[2], fields[3], 1]
            return library.write(fields[6], 0, 0, 0, 0, &box, offset(at: 4), nil, 0) == 0 ? done : nil
        case .write, .read:
            var box = (0..<6).map { fields[$0] }
            let (resource, level, stride, layer) = (fields[8], fields[9], fields[10], fields[11])
            guard level < 32 else { return nil }
            let code = command == .write
                ? library.write(resource, context, Int32(level), stride, layer, &box, offset(at: 6), nil, 0)
                : library.read(resource, context, level, stride, layer, &box, offset(at: 6), nil, 0)
            return code == 0 ? done : nil
        case .capabilityInfo:
            guard fields[0] < 2, room >= Self.headerSize + 16 else { return nil }
            answer[0] = fields[0] + 1
            library.describeCapabilities(answer[0], answer + 1, answer + 2)
            return (Answer.capabilityInfo, Self.headerSize + 16)
        case .capabilities:
            var (version, length): (UInt32, UInt32) = (0, 0)
            guard (1...2).contains(fields[0]) else { return nil }
            library.describeCapabilities(fields[0], &version, &length)
            guard length > 0, room >= Self.headerSize + Int(length) else { return nil }
            library.fillCapabilities(fields[0], min(fields[1], version), answer)
            return (Answer.capabilities, Self.headerSize + Int(length))
        case .createContext:
            return library.createContext(context, min(fields[0], 63), fields + 2) == 0 ? done : nil
        case .destroyContext:
            library.destroyContext(context)
            return done
        case .attachResource:
            library.attachResource(signed(context), signed(fields[0]))
            return done
        case .detachResource:
            library.detachResource(signed(context), signed(fields[0]))
            return done
        case .submit:
            let length = Int(fields[0])
            guard length <= size - command.size, length % 4 == 0 else { return nil }
            return library.submit(fields + 2, signed(context), Int32(length / 4)) == 0 ? done : nil
        }
    }

    // MARK: Memory of FreeBSD

    /// Each entry has an address of 8 bytes, a length of 4 bytes and 4 unused bytes.
    private func attachMemory(
        to resource: UInt32, count: Int, entries: UnsafePointer<UInt32>, space: Int
    ) -> Bool {
        guard let device, count > 0, count <= space / 16 else { return false }
        detachMemory(of: resource)
        var mappings: [VZGuestMemoryMapping] = []
        // The library keeps the pointer, so this is freed only in detachMemory.
        let list = UnsafeMutablePointer<iovec>.allocate(capacity: count)
        for index in 0..<count {
            let entry = UnsafeRawPointer(entries + index * 4)
            let address = entry.loadUnaligned(as: UInt64.self)
            let length = Int(entry.load(fromByteOffset: 8, as: UInt32.self))
            // Nil if this is not memory of FreeBSD.
            guard length > 0, let mapping = device.guestMemoryMapping(atPhysicalAddress: address, length: length)
            else {
                list.deallocate()
                return false
            }
            mappings.append(mapping)
            list[index] = iovec(iov_base: mapping.mutableBytes, iov_len: length)
        }
        guard library.attachMemory(Int32(bitPattern: resource), list, Int32(count)) == 0 else {
            list.deallocate()
            return false
        }
        memory[resource] = mappings
        return true
    }

    private func detachMemory(of resource: UInt32) {
        guard memory[resource] != nil else { return }
        var list: UnsafeMutablePointer<iovec>?
        var count: Int32 = 0
        library.detachMemory(Int32(bitPattern: resource), &list, &count)
        list?.deallocate()
        memory[resource] = nil
    }
}

@available(macOS 27, *)
extension GraphicsDevice: VZCustomVirtioDeviceConfigurationDelegate, VZCustomVirtioDeviceDelegate {
    func customVirtioConfiguration(
        _ configuration: VZCustomVirtioDeviceConfiguration, didCreateDevice device: VZCustomVirtioDevice
    ) {
        device.delegate = self
        self.device = device
    }

    func customVirtioDevice(_ device: VZCustomVirtioDevice, didReceiveNotificationFor queue: VZVirtioQueue) {
        while let element = queue.nextElement() { handle(element) }
    }

    /// FreeBSD may have sent commands before it was ready.
    func customVirtioDeviceDidAcceptDriverOk(_ device: VZCustomVirtioDevice) {
        for index in 0..<2 as Range<UInt16> {
            guard let queue = device.queue(at: index) else { continue }
            customVirtioDevice(device, didReceiveNotificationFor: queue)
        }
    }

    /// FreeBSD starts again, or its driver does.
    func customVirtioDeviceWillReset(_ device: VZCustomVirtioDevice) {
        library.run {
            for resource in Array(memory.keys) { detachMemory(of: resource) }
            library.reset()
        }
    }
}
