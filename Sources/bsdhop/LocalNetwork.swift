import Foundation

/// The networks that this Mac is connected to directly, such as Wi-Fi.
enum LocalNetwork {
    /// True if the address belongs to this Mac or to one of its networks. An address
    /// from the internet does not, and neither does one from a VPN.
    static func contains(_ peer: sockaddr_storage) -> Bool {
        guard let address = bytes(peer) else { return false }
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return false }
        defer { freeifaddrs(first) }
        return sequence(first: first, next: { $0?.pointee.ifa_next }).contains { item in
            guard let interface = item?.pointee, let own = interface.ifa_addr, let mask = interface.ifa_netmask,
                interface.ifa_flags & UInt32(IFF_UP) != 0, interface.ifa_flags & UInt32(IFF_POINTOPOINT) == 0,
                let ownBytes = bytes(own), let maskBytes = bytes(mask, family: own.pointee.sa_family),
                ownBytes.count == address.count
            else { return false }
            return zip(zip(address, ownBytes), maskBytes).allSatisfy { ($0.0 ^ $0.1) & $1 == 0 }
        }
    }

    private static func bytes(_ address: sockaddr_storage) -> [UInt8]? {
        withUnsafePointer(to: address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bytes($0) }
        }
    }

    /// The 4 or 16 bytes of an address. In a mask, the family is not always set.
    private static func bytes(_ address: UnsafePointer<sockaddr>, family: sa_family_t? = nil) -> [UInt8]? {
        let raw = UnsafeRawPointer(address)
        switch Int32(family ?? address.pointee.sa_family) {
        case AF_INET:
            return withUnsafeBytes(of: raw.loadUnaligned(as: sockaddr_in.self).sin_addr, Array.init)
        case AF_INET6:
            var result = withUnsafeBytes(of: raw.loadUnaligned(as: sockaddr_in6.self).sin6_addr, Array.init)
            // macOS writes the number of the interface into its own fe80:: addresses.
            if result[0] == 0xfe, result[1] & 0xc0 == 0x80, family == nil { (result[2], result[3]) = (0, 0) }
            return result
        default:
            return nil
        }
    }
}
