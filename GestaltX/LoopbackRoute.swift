// SPDX-License-Identifier: GPL-3.0-only
import Foundation
#if canImport(Network)
import Network
#endif
#if canImport(Darwin)
import Darwin
#endif

/// Discovers candidate loopback-VPN gateway addresses and probes whether the RSD
/// port is actually reachable — a real connection attempt, never "some utun
/// exists, assume ready". A plain proxy VPN raises a utun with no RSD listener,
/// which this correctly reports as not ready.
enum LoopbackRoute {
    /// RSD port exposed by the loopback VPN tunnel (LocalDevVPN default).
    static let rsdPort: UInt16 = 49152

    /// Well-known loopback-VPN gateways, plus any the user configured. 127.0.0.1
    /// is intentionally excluded (dialling it wedges remotepairingdeviced).
    static func candidateHosts(userConfigured: [String]) -> [String] {
        var hosts: [String] = []
        for h in userConfigured {
            let t = h.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty && t != "127.0.0.1" && !hosts.contains(t) { hosts.append(t) }
        }
        for fallback in ["10.7.0.1", "10.7.0.2", "10.7.0.3", "10.0.0.1", "172.16.0.1"] where !hosts.contains(fallback) {
            hosts.append(fallback)
        }
        return hosts
    }

    /// Probe each host's RSD port in turn; returns the first that accepts a TCP
    /// connection within `timeout`, or nil if none do.
    static func firstReachable(in hosts: [String], port: UInt16 = rsdPort, timeout: TimeInterval = 1.2) async -> String? {
        #if canImport(Network)
        await withTaskGroup(of: String?.self) { group in
            for host in hosts {
                group.addTask { await probe(host: host, port: port, timeout: timeout) ? host : nil }
            }
            for await result in group {
                if let host = result {
                    group.cancelAll()
                    return host
                }
            }
            return nil
        }
        #else
        return nil
        #endif
    }

    /// Direct loopback candidates: this device's own interface IPv4s in
    /// IPv4-mapped IPv6 spelling (`::ffff:<ip>`). Dialling 62078 that way
    /// slips past the container sandbox's `localhost:<port>` deny rule (it
    /// matches the IPv4 spelling only), so no VPN is needed.
    static func directMappedHosts() -> [String] {
        var out: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return out }
        defer { freeifaddrs(first) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let p = cursor {
            defer { cursor = p.pointee.ifa_next }
            let name = String(cString: p.pointee.ifa_name)
            guard let sa = p.pointee.ifa_addr,
                  !name.hasPrefix("lo"), !name.hasPrefix("utun") else { continue }
            let family = sa.pointee.sa_family
            if family == UInt8(AF_INET) {
                var addr = sockaddr_in()
                memcpy(&addr, sa, MemoryLayout<sockaddr_in>.size)
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                var inAddr = addr.sin_addr
                inet_ntop(AF_INET, &inAddr, &buf, socklen_t(INET_ADDRSTRLEN))
                let mapped = "::ffff:" + String(cString: buf)
                if !out.contains(mapped) { out.append(mapped) }
            } else if family == UInt8(AF_INET6) {
                var addr = sockaddr_in6()
                memcpy(&addr, sa, MemoryLayout<sockaddr_in6>.size)
                var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                inet_ntop(AF_INET6, &addr.sin6_addr, &buf, socklen_t(INET6_ADDRSTRLEN))
                let v6 = String(cString: buf).lowercased()
                // Global / ULA only: link-local (fe80::) is sandbox-blocked,
                // ::1 is the loopback the daemon refuses.
                if !v6.hasPrefix("fe80:"), v6 != "::1", !v6.hasPrefix("::ffff:"),
                   !out.contains(v6) {
                    out.append(v6)
                }
            }
        }
        return out
    }

    /// Probe lockdownd's port directly (62078). Unlike `firstReachable` this
    /// allows the loopback path: the mapped self-connection travels over lo0,
    /// and prohibiting loopback here would reject the very route being probed.
    static func firstDirectReachable(in hosts: [String], port: UInt16 = 62078, timeout: TimeInterval = 1.2) async -> String? {
        await withTaskGroup(of: String?.self) { group in
            for host in hosts {
                group.addTask { await probeDirectBSD(host: host, port: port, timeout: timeout) ? host : nil }
            }
            for await result in group {
                if let host = result {
                    group.cancelAll()
                    return host
                }
            }
            return nil
        }
    }

    /// Plain BSD connect against `[::ffff:<ip>]:<port>`. NWConnection refuses or
    /// mishandles the IPv4-mapped literal, so the direct probe dials the same
    /// socket the native tunnel will use.
    private static func probeDirectBSD(host: String, port: UInt16, timeout: TimeInterval) async -> Bool {
        await Task.detached(priority: .utility) {
            var sin6 = sockaddr_in6()
            sin6.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            sin6.sin6_family = sa_family_t(AF_INET6)
            sin6.sin6_port = port.bigEndian
            guard inet_pton(AF_INET6, host, &sin6.sin6_addr) == 1 else { return false }
            let fd = socket(AF_INET6, SOCK_STREAM, 0)
            guard fd >= 0 else { return false }
            defer { close(fd) }
            let flags = fcntl(fd, F_GETFL, 0)
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
            let rc = withUnsafePointer(to: &sin6) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    connect(fd, sa, socklen_t(MemoryLayout<sockaddr_in6>.size))
                }
            }
            if rc == 0 { return true }
            guard errno == EINPROGRESS else { return false }
            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let pr = poll(&pfd, 1, Int32(timeout * 1000))
            guard pr > 0 else { return false }
            var soErr: Int32 = 0
            var len = socklen_t(MemoryLayout<Int32>.size)
            getsockopt(fd, SOL_SOCKET, SO_ERROR, &soErr, &len)
            return soErr == 0
        }.value
    }

    #if canImport(Network)
    private static func probe(host: String, port: UInt16, timeout: TimeInterval, allowLoopback: Bool = false) async -> Bool {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return false }
        let params = NWParameters.tcp
        if !allowLoopback {
            params.prohibitedInterfaceTypes = [.loopback]
        }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let finished = ManagedAtomicFlag()
            let finish: (Bool) -> Void = { ok in
                if finished.testAndSet() { connection.cancel(); continuation.resume(returning: ok) }
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(true)
                case .failed, .cancelled: finish(false)
                default: break
                }
            }
            connection.start(queue: .global(qos: .utility))
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { finish(false) }
        }
    }
    #endif
}

/// A tiny one-shot flag so the probe resumes its continuation exactly once.
private final class ManagedAtomicFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    /// Returns true the first time it is called, false afterwards.
    func testAndSet() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
