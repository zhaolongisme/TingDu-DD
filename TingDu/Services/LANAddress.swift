import Foundation
import Darwin

enum LANAddress {
    /// 返回当前可用的局域网 IPv4 地址，Wi-Fi（en0）优先。
    static func currentIPv4Addresses() -> [String] {
        var entries: [(name: String, ip: String)] = []
        var interfacePointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfacePointer) == 0, let first = interfacePointer else {
            return []
        }
        defer { freeifaddrs(interfacePointer) }

        var current: UnsafeMutablePointer<ifaddrs>? = first
        while let pointer = current {
            let interface = pointer.pointee
            let flags = interface.ifa_flags
            if (flags & UInt32(IFF_UP)) != 0,
               (flags & UInt32(IFF_LOOPBACK)) == 0,
               let address = interface.ifa_addr,
               address.pointee.sa_family == sa_family_t(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if !name.hasPrefix("pdp_ip"), !name.hasPrefix("awdl"), !name.hasPrefix("llw"), !name.hasPrefix("utun") {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    let result = getnameinfo(
                        address,
                        socklen_t(address.pointee.sa_len),
                        &host,
                        socklen_t(host.count),
                        nil,
                        0,
                        NI_NUMERICHOST
                    )
                    if result == 0 {
                        let ip = String(cString: host)
                        if !ip.hasPrefix("169.254."), !entries.contains(where: { $0.ip == ip }) {
                            entries.append((name, ip))
                        }
                    }
                }
            }
            current = interface.ifa_next
        }

        entries.sort { lhs, rhs in
            let left = interfacePriority(lhs.name)
            let right = interfacePriority(rhs.name)
            if left != right { return left < right }
            return lhs.ip < rhs.ip
        }
        return entries.map(\.ip)
    }

    private static func interfacePriority(_ name: String) -> Int {
        if name == "en0" { return 0 }
        if name == "en1" { return 1 }
        if name.hasPrefix("en") { return 2 }
        return 3
    }
}
