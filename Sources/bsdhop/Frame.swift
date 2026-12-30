import Foundation

/// A message between macOS and the agent. See docs/protocol.md.
struct Frame: Sendable {
    enum Kind: UInt8 {
        case exec = 0x01
        case stdin = 0x02
        case signal = 0x03
        case credit = 0x04
        case ping = 0x05
        case shutdown = 0x06
        case connect = 0x07
        case status = 0x08
        case terminal = 0x09
        case resize = 0x0a
        case forward = 0x0b
        case use = 0x0c
        case suspend = 0x0d
        case hello = 0x11
        case pong = 0x12
        case stdout = 0x13
        case stderr = 0x14
        case exit = 0x15
        case failed = 0x16
        case received = 0x18
    }

    static let magic: [UInt8] = [0xb5, 0xdb]
    static let headerSize = 11
    static let maxPayload = 65536
    /// An exec frame has to fit in the input buffer of the serial port.
    static let maxExec = 16384
    static let version: UInt8 = 3
    /// How many bytes of a command's input or output may be waiting.
    static let window = 65536

    var kind: Kind
    var id: UInt32 = 0
    var payload: [UInt8] = []

    var size: Int { Self.headerSize + payload.count }

    /// The payload read as a 4-byte number.
    var number: Int {
        payload.count == 4 ? Int(Self.number(payload[...])) : 0
    }

    var encoded: Data {
        var data = Data(capacity: size)
        data.append(contentsOf: Self.magic)
        data.append(kind.rawValue)
        data.append(contentsOf: Self.bytes(id))
        data.append(contentsOf: Self.bytes(UInt32(payload.count)))
        data.append(contentsOf: payload)
        return data
    }

    static func credit(_ count: Int, id: UInt32 = 0) -> Frame {
        Frame(kind: .credit, id: id, payload: bytes(UInt32(count)))
    }

    static func failed(_ message: String, code: UInt8 = 255) -> Frame {
        Frame(kind: .failed, payload: [code] + Array(message.utf8))
    }

    static func bytes(_ number: UInt32) -> [UInt8] {
        withUnsafeBytes(of: number.bigEndian, Array.init)
    }

    static func number(_ bytes: ArraySlice<UInt8>) -> UInt32 {
        bytes.reduce(0) { $0 << 8 | UInt32($1) }
    }
}

/// Collects bytes and cuts them into frames.
struct FrameDecoder {
    private var buffer: [UInt8] = []

    /// Adds bytes and returns all frames that are now complete.
    /// Skips bytes that are not a frame, and frames of an unknown kind.
    mutating func push(_ bytes: some Sequence<UInt8>) -> [Frame] {
        buffer.append(contentsOf: bytes)
        var frames: [Frame] = []
        var start = 0
        while buffer.count - start >= Frame.headerSize {
            let length = Int(Frame.number(buffer[(start + 7)..<(start + 11)]))
            guard buffer[start] == Frame.magic[0], buffer[start + 1] == Frame.magic[1],
                  length <= Frame.maxPayload
            else {
                start += 1
                continue
            }
            let end = start + Frame.headerSize + length
            guard buffer.count >= end else { break }
            if let kind = Frame.Kind(rawValue: buffer[start + 2]) {
                frames.append(Frame(
                    kind: kind,
                    id: Frame.number(buffer[(start + 3)..<(start + 7)]),
                    payload: Array(buffer[(start + Frame.headerSize)..<end])
                ))
            }
            start = end
        }
        buffer.removeFirst(start)
        return frames
    }
}
