/// An amount of memory or disk space, written as 512M or 4G.
struct ByteSize: CustomStringConvertible {
    let bytes: UInt64

    init(bytes: UInt64) { self.bytes = bytes }
    init(gigabytes: UInt64) { bytes = gigabytes << 30 }

    /// Reads "512M", "4G" or "4GB". The unit is needed, because 4 alone could mean anything.
    init?(_ text: String) {
        var digits = text.uppercased()
        if digits.hasSuffix("B") { digits.removeLast() }
        guard let unit = digits.popLast(), let shift = ["M": 20, "G": 30, "T": 40][unit],
              digits.allSatisfy(\.isASCII), let number = UInt64(digits), number > 0,
              number <= UInt64(Int64.max) >> shift
        else { return nil }
        bytes = number << shift
    }

    var description: String {
        bytes % (1 << 30) == 0 ? "\(bytes >> 30)G" : "\(bytes >> 20)M"
    }
}
