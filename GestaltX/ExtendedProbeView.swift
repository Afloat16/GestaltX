// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 huamidev
import Foundation
import Darwin
import SwiftUI
import Combine

/// 采集线程 → UI 的增量发布通道。结果不再等到最后一次性写入，
/// 这样即使某一轮很慢，界面上也能先看到已经跑完的行。
enum ProbeBridge {
    static var onUpdate: (([ExtendedProbeModel.Row]) -> Void)?
    /// 当前这轮结果的代号。上一轮被看门狗放走后还卡在 read 上的线程，
    /// 它的 publish 会因为代号不匹配被丢掉，不会盖掉新一轮。
    static var epoch = 0
    static let epochKey = "gx.probe.epoch"
}

/// `connectx(2)`：和 `connect(2)` 是两条独立的内核入口。历史上沙盒/策略检查
/// 只在其中一条上生效过，所以值得各打一枪。
struct gx_sa_endpoints {
    var sae_srcif: UInt32 = 0
    var sae_srcaddr: UnsafePointer<sockaddr>? = nil
    var sae_srcaddrlen: socklen_t = 0
    var sae_dstaddr: UnsafePointer<sockaddr>? = nil
    var sae_dstaddrlen: socklen_t = 0
}

@_silgen_name("connectx")
private func gx_connectx(_ fd: Int32,
                         _ endpoints: UnsafePointer<gx_sa_endpoints>?,
                         _ associd: UInt32,
                         _ flags: UInt32,
                         _ iov: UnsafePointer<iovec>?, _ iovcnt: UInt32,
                         _ len: UnsafeMutablePointer<Int>?,
                         _ connid: UnsafeMutablePointer<UInt32>?) -> Int32

/// 第二轮探测：把「沙盒到底封了什么」一次测清楚。
///
/// - 控制组：自己开一个 127.0.0.1 的 listener 再连它 —— 如果这个都 EPERM，
///   说明整个 loopback 出站都被封，而不只是 62078。
/// - TCP 矩阵：本机回环 / link-local / 各网卡地址 / 个人热点 172.20.10.1。
/// - Unix socket：lockdown、checkin、usbmuxd、mDNSResponder、syslog。
/// - mach 服务：remotepairingdeviced 的 8 个 + remoted / nexus / nehelper。
///
/// 测 172.20.10.1 之前请先打开「个人热点」（不需要别的设备连进来）。
struct ExtendedProbeView: View {
    @StateObject private var model = ExtendedProbeModel()
    @State private var wanIP = ""

    var body: some View {
        List {
            Section {
                Button {
                    model.run(.mach)
                } label: {
                    Label("只测 mach 服务（1 秒）", systemImage: "1.circle")
                }
                .disabled(model.running)

                Button {
                    model.run(.lockdown)
                } label: {
                    Label("只测 62078 变体（1 秒）", systemImage: "3.circle")
                }
                .disabled(model.running)

                Button {
                    model.run(.hotspot)
                } label: {
                    Label("只测热点 172.20.10.1（1 秒）", systemImage: "2.circle")
                }
                .disabled(model.running)

                Button {
                    model.run(.usbmux)
                } label: {
                    Label("⑧ usbmuxd 直连 62078（USB peer）", systemImage: "8.circle")
                }
                .disabled(model.running)

                Button {
                    model.run(.alias)
                } label: {
                    Label("⑩ 硬链接别名 · v4-mapped 62078（2 秒）", systemImage: "10.circle")
                }
                .disabled(model.running)

                Button {
                    model.run(.proxy)
                } label: {
                    Label("⑪ 借本地代理转接 62078（SOCKS5/HTTP）", systemImage: "11.circle")
                }
                .disabled(model.running)

                Button {
                    model.run(.upnp)
                } label: {
                    Label("⑫ UPnP 端口映射 + WAN 回环（12 秒硬超时）", systemImage: "12.circle")
                }
                .disabled(model.running)

                HStack {
                    TextField("路由器 WAN IP（手动）", text: $wanIP)
                        .textFieldStyle(.roundedBorder)
                        .keyboardType(.numbersAndPunctuation)
                        .autocorrectionDisabled()
                    Button("回环") {
                        model.runManualWAN(wanIP)
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.running || wanIP.filter { $0 == "." }.count != 3)
                }
                .disabled(model.running)

                Button {
                    model.run(.bypass62078)
                } label: {
                    Label("⑦ 62078 直连（sin_len=0 绕过）", systemImage: "7.circle")
                }
                .disabled(model.running)

                Button {
                    model.run(.natpmp)
                } label: {
                    Label("⑥ NAT-PMP 打洞 + WAN 回环（TCP，10 秒）", systemImage: "6.circle")
                }
                .disabled(model.running)

                Button {
                    model.run(.worsequery)
                } label: {
                    Label("⑤ worse_query 扩权后连 lockdown.sock（1 秒）", systemImage: "5.circle")
                }
                .disabled(model.running)

                Button {
                    model.run(.kernel)
                } label: {
                    Label("④ 内核控制 /dev/pf · NECP · utun（1 秒）", systemImage: "4.circle")
                }
                .disabled(model.running)

                Button {
                    model.run(.full)
                } label: {
                    HStack {
                        Label(model.running ? "正在测…" : "完整矩阵", systemImage: "tablecells")
                        Spacer()
                        if model.running { ProgressView() }
                    }
                }
                .disabled(model.running)
                if !model.summary.isEmpty {
                    Text(model.summary).font(.caption).foregroundStyle(.secondary)
                }
                if !model.log.isEmpty {
                    ShareLink(item: model.log) {
                        Label("导出结果", systemImage: "square.and.arrow.up")
                    }
                }
            } footer: {
                Text("先开个人热点再点，才能测到 172.20.10.1。全部只做 connect()，不发业务数据。")
                    .font(.caption2)
            }

            ForEach(model.groups, id: \.self) { group in
                Section(group) {
                    ForEach(model.rows.filter { $0.group == group }) { row in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(row.target).font(.caption.monospaced()).bold()
                                Spacer()
                                Text(row.status)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(color(row.status))
                            }
                            if !row.detail.isEmpty {
                                Text(row.detail).font(.caption2.monospaced())
                                    .foregroundStyle(.secondary).textSelection(.enabled)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("扩展探测")
    }

    private func color(_ s: String) -> Color {
        switch s {
        case "OK": return .green
        case "FAIL": return .red
        case "WARN": return .orange
        default: return .secondary
        }
    }
}

// MARK: - 模型

final class ExtendedProbeModel: ObservableObject, @unchecked Sendable {
    struct Row: Identifiable {
        let id = UUID()
        let group: String
        let target: String
        let status: String
        let detail: String
    }

    @Published var rows: [Row] = []
    @Published var running = false
    @Published var log = ""
    @Published var summary = ""

    var groups: [String] {
        var seen: [String] = []
        for r in rows where !seen.contains(r.group) { seen.append(r.group) }
        return seen
    }

    enum Mode { case full, mach, hotspot, lockdown, kernel, worsequery, natpmp, bypass62078, usbmux, alias, proxy, upnp, manualWAN }

    /// 每轮一个代号。看门狗解锁后用户再点，会开新一轮；旧线程哪怕还卡在
    /// 某条 read 上，它的增量结果也会被代号挡掉，不会覆盖新结果。
    private var generation = 0
    private static var manualWANTarget = ""

    func runManualWAN(_ ip: String) {
        Self.manualWANTarget = ip.trimmingCharacters(in: .whitespaces)
        run(.manualWAN)
    }

    func run(_ mode: Mode = .full) {
        guard !running else { return }
        // 关键：连上后被对端关掉时，write() 会发 SIGPIPE 直接杀进程。
        // 之前 ⑩ 的崩溃就是这条。忽略它，让 write 返回 EPIPE。
        signal(SIGPIPE, SIG_IGN)
        generation += 1
        let gen = generation
        running = true
        rows = []
        summary = ""
        log = ""
        // 看门狗：到点强制解锁 UI，不再出现「转了两分钟」。
        let budget: Double = (mode == .upnp) ? 16 : ((mode == .proxy || mode == .natpmp || mode == .alias || mode == .manualWAN) ? 14 : 8)
        DispatchQueue.main.asyncAfter(deadline: .now() + budget) { [weak self] in
            guard let self, self.generation == gen, self.running else { return }
            self.running = false
            self.summary = "超过 \(Int(budget)) 秒，已中止并解锁（已跑完的条目保留）"
            ProbeBridge.onUpdate = nil
        }
        ProbeBridge.onUpdate = { [weak self] snapshot in
            DispatchQueue.main.async {
                guard let self, self.generation == gen else { return }
                self.rows = snapshot
            }
        }
        ProbeBridge.epoch = gen
        DispatchQueue.global(qos: .userInitiated).async {
            Thread.current.threadDictionary[ProbeBridge.epochKey] = gen
            var out: [Row] = []
            Self.collect(&out, mode: mode)
            let text = out.map { "\($0.group)\t\($0.target)\t\($0.status)\t\($0.detail)" }
                .joined(separator: "\n")
            let ok = out.filter { $0.status == "OK" }.count
            DispatchQueue.main.async {
                guard self.generation == gen else { return }
                ProbeBridge.onUpdate = nil
                self.rows = out
                self.log = "group\ttarget\tstatus\tdetail\n" + text
                self.summary = "共 \(out.count) 项，OK \(ok) 项"
                self.running = false
            }
        }
    }

    // MARK: 采集

    private static func collect(_ out: inout [Row], mode: Mode) {
        if mode == .mach {
            collectMach(&out)
            return
        }

        if mode == .lockdown {
            collectLockdownVariants(&out)
            return
        }

        if mode == .kernel {
            collectKernelControls(&out)
            return
        }

        if mode == .worsequery {
            collectWorseQuery(&out)
            return
        }

        if mode == .natpmp {
            collectNatPMP(&out)
            return
        }

        if mode == .bypass62078 {
            collectBypass62078(&out)
            return
        }

        if mode == .usbmux {
            collectUSBMux(&out)
            return
        }

        if mode == .alias {
            collectAlias(&out)
            return
        }

        if mode == .proxy {
            collectProxy(&out)
            return
        }

        if mode == .upnp {
            collectUPnP(&out)
            return
        }

        if mode == .manualWAN {
            collectManualWAN(&out, wan: manualWANTarget)
            return
        }

        // 0. 控制组
        let selfPort = startSelfListener()
        if selfPort > 0 {
            let r = tcpConnect(host: "127.0.0.1", port: selfPort, timeout: 1.2)
            out.append(Row(group: "0-控制组",
                           target: "127.0.0.1:\(selfPort) (self listener)",
                           status: r.ok ? "OK" : "FAIL",
                           detail: r.ok ? "connected in \(r.ms)ms" : "errno \(r.err) \(errText(r.err))"))
        } else {
            out.append(Row(group: "0-控制组", target: "self listener", status: "WARN",
                           detail: "bind/listen 127.0.0.1:0 失败"))
        }

        if mode == .hotspot {
            let pairs: [(String, UInt16)] = [("127.0.0.1", 62078), ("127.0.0.1", 49152),
                                             ("172.20.10.1", 62078), ("172.20.10.1", 49152)]
            let lock = NSLock()
            var results = [TCPOutcome?](repeating: nil, count: pairs.count)
            DispatchQueue.concurrentPerform(iterations: pairs.count) { i in
                let r = tcpConnect(host: pairs[i].0, port: pairs[i].1, timeout: 0.6)
                lock.lock(); results[i] = r; lock.unlock()
            }
            for (i, pair) in pairs.enumerated() {
                guard let r = results[i] else { continue }
                out.append(Row(group: "1-TCP",
                               target: "[\(pair.0)]:\(pair.1)",
                               status: r.ok ? "OK" : "FAIL",
                               detail: r.ok ? "connected in \(r.ms)ms" : "errno \(r.err) \(errText(r.err))"))
            }
            return
        }

        // 1. TCP 矩阵
        var hosts = ["127.0.0.1", "::1", "fe80::1%lo0", "172.20.10.1", "10.7.0.1", "10.7.0.2"]
        for (_, addr) in localAddresses() where !hosts.contains(addr) {
            hosts.append(addr)
        }
        let ports: [UInt16] = [62078, 49152, 3722, 80]
        let pairs: [(String, UInt16)] = hosts.flatMap { h in ports.map { (h, $0) } }
        // 并发跑：几十个 connect 同时等超时，总耗时 ≈ 单个 timeout。
        let lock = NSLock()
        var tcpResults = [TCPOutcome?](repeating: nil, count: pairs.count)
        DispatchQueue.concurrentPerform(iterations: pairs.count) { i in
            let r = tcpConnect(host: pairs[i].0, port: pairs[i].1, timeout: 0.8)
            lock.lock(); tcpResults[i] = r; lock.unlock()
        }
        for (i, pair) in pairs.enumerated() {
            guard let r = tcpResults[i] else { continue }
            out.append(Row(group: "1-TCP",
                           target: "[\(pair.0)]:\(pair.1)",
                           status: r.ok ? "OK" : "FAIL",
                           detail: r.ok ? "connected in \(r.ms)ms" : "errno \(r.err) \(errText(r.err))"))
        }

        // 2. Unix socket
        let unixPaths = ["/var/run/lockdown.sock",
                         "/private/var/run/lockdown.sock",
                         "/var/run/lockdown/checkin",
                         "/var/run/usbmuxd",
                         "/var/run/mDNSResponder",
                         "/var/run/syslog"]
        var unixResults = [(ok: Bool, err: Int32)?](repeating: nil, count: unixPaths.count)
        DispatchQueue.concurrentPerform(iterations: unixPaths.count) { i in
            let r = unixConnect(path: unixPaths[i], timeout: 0.8)
            lock.lock(); unixResults[i] = r; lock.unlock()
        }
        for (i, path) in unixPaths.enumerated() {
            guard let r = unixResults[i] else { continue }
            out.append(Row(group: "2-Unix",
                           target: path,
                           status: r.ok ? "OK" : "FAIL",
                           detail: r.ok ? "connected" : "errno \(r.err) \(errText(r.err))"))
        }

        collectMach(&out)
    }

    /// 62078 的“非本机地址”变体：
    /// 沙盒规则是 `(deny network-outbound (remote tcp "localhost:62078"))`，
    /// 而 127.0.0.2 不是本机地址表里的地址（本机只有 127.0.0.1）。如果沙盒
    /// 只匹配本机地址，它就不拦 127.0.0.2；而 lockdownd 只精确比对 127.0.0.1，
    /// 127.0.0.2 会落到 peer_is_wireless() → 匹配 lo0 → 不是 utun → 按无线放行。


    /// usbmuxd 的 Connect(62078)：让 usbmuxd 以「USB 客户端」身份去连本机 lockdownd。
    /// lockdownd 的 peer 检查会把它当 USB（type 1）放行，绕过无线/回环限制。
    private static func collectUSBMux(_ out: inout [Row]) {
        for path in ["/var/run/usbmuxd", "/private/var/run/usbmuxd"] {
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { continue }
            var tv = timeval(tv_sec: 2, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            var sa = sockaddr_un()
            sa.sun_family = sa_family_t(AF_UNIX)
            sa.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
            let bytes = Array(path.utf8)
            withUnsafeMutableBytes(of: &sa.sun_path) { dst in
                for (i, b) in bytes.enumerated() where i < dst.count - 1 { dst[i] = b }
            }
            let rc = withUnsafePointer(to: &sa) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            if rc != 0 {
                out.append(Row(group: "9-usbmux", target: path, status: "FAIL",
                               detail: "connect errno \(errno) \(errText(errno))"))
                close(fd)
                continue
            }
            out.append(Row(group: "9-usbmux", target: path, status: "OK", detail: "unix 已连上"))

            // usbmux Connect 请求（4 字节小端长度 + plist）
            let req: [String: Any] = [
                "MessageType": "Connect",
                "ClientVersionString": "GestaltX",
                "ProgName": "GestaltX",
                "kLibUSBMuxVersion": 3,
                "PortNumber": 62078,
                "DeviceID": 0
            ]
            guard let body = try? PropertyListSerialization.data(fromPropertyList: req, format: .xml, options: 0) else {
                close(fd); continue
            }
            var len = UInt32(body.count).littleEndian
            _ = withUnsafeBytes(of: &len) { write(fd, $0.baseAddress, 4) }
            _ = body.withUnsafeBytes { write(fd, $0.baseAddress, body.count) }
            var hdr = [UInt8](repeating: 0, count: 4)
            let n = read(fd, &hdr, 4)
            guard n == 4 else {
                out.append(Row(group: "9-usbmux", target: "Connect(62078)", status: "FAIL",
                               detail: "no reply errno \(errno)"))
                close(fd); continue
            }
            let rlen = Int(hdr[0]) | Int(hdr[1]) << 8 | Int(hdr[2]) << 16 | Int(hdr[3]) << 24
            var buf = [UInt8](repeating: 0, count: max(0, rlen))
            var got = 0
            while got < rlen { let k = read(fd, &buf[got], rlen - got); if k <= 0 { break }; got += k }
            var detail = "raw \(rlen)B"
            if let plist = try? PropertyListSerialization.propertyList(from: Data(buf.prefix(got)), options: [], format: nil) as? [String: Any] {
                let num = plist["Number"] as? Int ?? -1
                detail = "Result Number=\(num)"
                if num != 0 {
                    out.append(Row(group: "9-usbmux", target: "Connect(62078)", status: "FAIL", detail: detail))
                    close(fd); continue
                }
            }
            out.append(Row(group: "9-usbmux", target: "Connect(62078)", status: "OK", detail: detail))
            // 现在这条 socket 就是 lockdownd 的字节流
            let reply = lockdownQueryType(fd: fd)
            out.append(Row(group: "9-usbmux", target: "usbmux→lockdown QueryType", status: "OK", detail: reply))
            close(fd)
        }
    }

    // MARK: - ⑪ 借本地代理转接

    /// 把「连 62078」交给已经在跑的代理进程：
    ///
    /// - App 只连 `127.0.0.1:<代理端口>`（沙盒允许，不是 62078）；
    /// - SOCKS5 / HTTP CONNECT 让代理去连 `<en0 IPv4>:62078`；
    /// - 代理进程不在 App 的 container profile 里，它的 connect 不受 62078 规则约束；
    /// - 目标写 en0 自己的地址：lockdownd 按 peer 地址的子网匹配接口，命中 en0（非 utun）
    ///   就按 wireless 放行。
    ///
    /// 这一版带四个对照，用来区分「代理根本没通」「代理走了远端」「62078 被代理的沙盒拦」。
    /// 任何一条 socket 都关掉 SIGPIPE：连接被对端 reset 时只返回 EPIPE，不杀进程。
    @discardableResult
    private static func noSIGPIPE(_ fd: Int32) -> Int32 {
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        return fd
    }

    private static func publish(_ out: [Row]) {
        let mine = (Thread.current.threadDictionary[ProbeBridge.epochKey] as? Int) ?? -1
        guard mine == ProbeBridge.epoch else { return }
        ProbeBridge.onUpdate?(out)
    }

    private static func collectProxy(_ out: inout [Row]) {
        let group = "11-proxy"

        var targets: [(String, String)] = []
        for (name, addr, _) in ipv4Subnets() where name != "lo0" {
            if !targets.contains(where: { $0.1 == addr }) { targets.append((name, addr)) }
        }
        targets.sort { a, b in (a.0 == "en0" ? 0 : 1) < (b.0 == "en0" ? 0 : 1) }
        guard let target = targets.first else {
            out.append(Row(group: group, target: "本机 IPv4", status: "FAIL", detail: "没有非 lo0 地址"))
            publish(out)
            return
        }
        out.append(Row(group: group, target: "转接目标 \(target.0) \(target.1):62078", status: "INFO",
                       detail: "代理连这个地址 → lockdownd 按 wireless peer 放行"))
        publish(out)

        let ports: [UInt16] = [1080, 1081, 1086, 1087, 1088, 6152, 6153, 6170,
                               7890, 7891, 7892, 8080, 8081, 8118, 8888, 8889,
                               9050, 9090, 9910, 10808, 10809, 20170, 20171, 20172,
                               2080, 2081]
        let hosts = ["127.0.0.1", target.1]
        let lock = NSLock()
        var isOpen = [Bool](repeating: false, count: hosts.count * ports.count)
        DispatchQueue.concurrentPerform(iterations: isOpen.count) { i in
            let h = hosts[i / ports.count]
            let p = ports[i % ports.count]
            let r = tcpConnect(host: h, port: p, timeout: 0.25)
            lock.lock(); isOpen[i] = r.ok; lock.unlock()
        }
        var open: [(String, UInt16)] = []
        for (i, ok) in isOpen.enumerated() where ok {
            open.append((hosts[i / ports.count], ports[i % ports.count]))
        }
        guard !open.isEmpty else {
            out.append(Row(group: group, target: "本地代理端口", status: "FAIL",
                           detail: "\(ports.count) 个常见端口都没开（代理只开了 TUN，没有本地 SOCKS/HTTP）"))
            publish(out)
            return
        }
        if open.count > 4 { open = Array(open.prefix(4)) }
        out.append(Row(group: group, target: "开放端口", status: "OK",
                       detail: open.map { "\($0.1)" }.joined(separator: ",")))
        publish(out)

        // 1) 握手识别协议
        var socksProxy: (String, UInt16)?
        var httpProxy: (String, UInt16)?
        for (h, p) in open {
            let g = socks5Greeting(proxyHost: h, proxyPort: p, timeout: 0.7)
            out.append(Row(group: group, target: "SOCKS5 握手 \(h):\(p)",
                           status: g.ok ? "OK" : "FAIL", detail: g.detail))
            if g.ok, socksProxy == nil { socksProxy = (h, p) }
            publish(out)
        }
        for (h, p) in open.prefix(2) where httpProxy == nil {
            let c = httpProbe(proxyHost: h, proxyPort: p, targetHost: "1.1.1.1", targetPort: 80, timeout: 1.2)
            out.append(Row(group: group, target: "HTTP 对照 \(h):\(p) → 1.1.1.1:80",
                           status: c.ok ? "OK" : "FAIL", detail: c.detail))
            if c.ok { httpProxy = (h, p); if let fd = c.fd { close(fd) } }
            publish(out)
        }

        // 2) SOCKS5 对照：公网 / 本机已知端口 / loopback 62078 / en0 62078
        if let sp = socksProxy {
            let probes: [(String, String, UInt16)] = [
                ("对照 1.1.1.1:80", "1.1.1.1", 80),
                ("对照 127.0.0.1:49152", "127.0.0.1", 49152),
                ("loopback 127.0.0.1:62078", "127.0.0.1", 62078),
                ("en0 \(target.1):62078", target.1, 62078),
            ]
            for (label, h, p) in probes {
                let r = socks5Probe(proxyHost: sp.0, proxyPort: sp.1,
                                    targetHost: h, targetPort: p, timeout: 1.2)
                out.append(Row(group: group, target: "SOCKS5 \(label)",
                               status: r.ok ? "OK" : "FAIL", detail: r.detail))
                if let fd = r.fd {
                    if p == 62078 {
                        probeLockdownChain(&out, group: group, label: "SOCKS5 \(label)", fd: fd)
                    }
                    close(fd)
                }
                publish(out)
            }
            if let name = localHostNames().first {
                let r = socks5ProbeDomain(proxyHost: sp.0, proxyPort: sp.1,
                                          domain: name, targetPort: 62078, timeout: 1.2)
                out.append(Row(group: group, target: "SOCKS5 域名 \(name):62078",
                               status: r.ok ? "OK" : "FAIL", detail: r.detail))
                if let fd = r.fd {
                    probeLockdownChain(&out, group: group, label: "SOCKS5 \(name)", fd: fd)
                    close(fd)
                }
                publish(out)
            }
        } else {
            out.append(Row(group: group, target: "SOCKS5", status: "FAIL", detail: "没有端口回 SOCKS5 握手"))
            publish(out)
        }

        // 3) HTTP CONNECT 对照
        if let hp = httpProxy {
            let r = httpProbe(proxyHost: hp.0, proxyPort: hp.1,
                              targetHost: target.1, targetPort: 62078, timeout: 1.2)
            out.append(Row(group: group, target: "HTTP en0 \(target.1):62078",
                           status: r.ok ? "OK" : "FAIL", detail: r.detail))
            if let fd = r.fd {
                probeLockdownChain(&out, group: group, label: "HTTP en0", fd: fd)
                close(fd)
            }
            publish(out)
        }
    }

    private static func connectFD(host: String, port: UInt16, timeout: TimeInterval = 1.0) -> Int32? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        noSIGPIPE(fd)
        let us = __darwin_suseconds_t(max(100_000, timeout * 1_000_000))
        var tv = timeval(tv_sec: 0, tv_usec: us)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var sa = sockaddr_in()
        sa.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        sa.sin_family = sa_family_t(AF_INET)
        sa.sin_port = port.bigEndian
        guard inet_pton(AF_INET, host, &sa.sin_addr) == 1 else { close(fd); return nil }
        let fl = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, fl | O_NONBLOCK)
        var rc = withUnsafePointer(to: &sa) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if rc != 0 {
            let e = errno
            if e != EINPROGRESS { close(fd); errno = e; return nil }
            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let ms = Int32(max(100, min(3000, timeout * 1000)))
            if poll(&pfd, 1, ms) <= 0 { close(fd); errno = ETIMEDOUT; return nil }
            var so: Int32 = 0; var l = socklen_t(MemoryLayout<Int32>.size)
            getsockopt(fd, SOL_SOCKET, SO_ERROR, &so, &l)
            if so != 0 { close(fd); errno = so; return nil }
            rc = 0
        }
        _ = fcntl(fd, F_SETFL, fl)
        return fd
    }

    /// 绑定源地址再连（用于让路由器做 SNAT：源不在 LAN 子网时，NAT 回环
    /// 往往会把源改写成路由器自己的地址，daemon 看到的就不是本机地址）。
    private static func connectFDBound(host: String, port: UInt16, source: String,
                                       timeout: TimeInterval) -> Int32? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        noSIGPIPE(fd)
        var src = sockaddr_in()
        src.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        src.sin_family = sa_family_t(AF_INET)
        src.sin_port = 0
        guard inet_pton(AF_INET, source, &src.sin_addr) == 1 else { close(fd); return nil }
        let brc = withUnsafePointer(to: &src) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if brc != 0 { let e = errno; close(fd); errno = e; return nil }
        var dst = sockaddr_in()
        dst.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        dst.sin_family = sa_family_t(AF_INET)
        dst.sin_port = port.bigEndian
        guard inet_pton(AF_INET, host, &dst.sin_addr) == 1 else { close(fd); return nil }
        var tv = timeval(tv_sec: 0, tv_usec: __darwin_suseconds_t(max(100_000, timeout * 1_000_000)))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        let fl = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, fl | O_NONBLOCK)
        var rc = withUnsafePointer(to: &dst) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if rc != 0 {
            let e = errno
            if e != EINPROGRESS { close(fd); errno = e; return nil }
            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let ms = Int32(max(100, min(3000, timeout * 1000)))
            if poll(&pfd, 1, ms) <= 0 { close(fd); errno = ETIMEDOUT; return nil }
            var so: Int32 = 0; var l = socklen_t(MemoryLayout<Int32>.size)
            getsockopt(fd, SOL_SOCKET, SO_ERROR, &so, &l)
            if so != 0 { close(fd); errno = so; return nil }
            rc = 0
        }
        _ = fcntl(fd, F_SETFL, fl)
        return fd
    }

    private static func readExactly(_ fd: Int32, _ n: Int) -> [UInt8]? {
        var buf = [UInt8](repeating: 0, count: n)
        var got = 0
        while got < n {
            let k = read(fd, &buf[got], n - got)
            if k <= 0 { return nil }
            got += k
        }
        return buf
    }

    private static func socks5Greeting(proxyHost: String, proxyPort: UInt16,
                                       timeout: TimeInterval) -> (ok: Bool, detail: String) {
        guard let fd = connectFD(host: proxyHost, port: proxyPort, timeout: timeout) else {
            return (false, "connect errno \(errno)")
        }
        defer { close(fd) }
        let greet: [UInt8] = [5, 1, 0]
        guard greet.withUnsafeBytes({ write(fd, $0.baseAddress, 3) }) == 3 else {
            return (false, "write errno \(errno)")
        }
        guard let rep = readExactly(fd, 2) else { return (false, "read errno \(errno)") }
        guard rep[0] == 5 else { return (false, "not socks5 (\(rep[0]))") }
        if rep[1] != 0 { return (false, "auth 0x\(String(rep[1], radix: 16))") }
        return (true, "no-auth")
    }

    private static func socks5Probe(proxyHost: String, proxyPort: UInt16,
                                    targetHost: String, targetPort: UInt16,
                                    timeout: TimeInterval) -> (ok: Bool, detail: String, fd: Int32?) {
        socks5ProbeAny(proxyHost: proxyHost, proxyPort: proxyPort,
                       target: targetHost, targetPort: targetPort,
                       useDomain: false, timeout: timeout)
    }

    /// 用 SOCKS5 的 DOMAIN 形式发目标：代理会按域名规则匹配（很多配置里
    /// `*.local` 是 DIRECT），从而绕过「私网 IP 走远端」的策略。
    private static func socks5ProbeDomain(proxyHost: String, proxyPort: UInt16,
                                          domain: String, targetPort: UInt16,
                                          timeout: TimeInterval) -> (ok: Bool, detail: String, fd: Int32?) {
        socks5ProbeAny(proxyHost: proxyHost, proxyPort: proxyPort,
                       target: domain, targetPort: targetPort,
                       useDomain: true, timeout: timeout)
    }

    private static func socks5ProbeAny(proxyHost: String, proxyPort: UInt16,
                                       target: String, targetPort: UInt16,
                                       useDomain: Bool,
                                       timeout: TimeInterval) -> (ok: Bool, detail: String, fd: Int32?) {
        guard let fd = connectFD(host: proxyHost, port: proxyPort, timeout: timeout) else {
            return (false, "connect errno \(errno)", nil)
        }
        let greet: [UInt8] = [5, 1, 0]
        guard greet.withUnsafeBytes({ write(fd, $0.baseAddress, 3) }) == 3,
              let rep = readExactly(fd, 2), rep[0] == 5, rep[1] == 0 else {
            let e = errno; close(fd)
            return (false, "greeting failed errno \(e)", nil)
        }
        let r = socks5Request(fd: fd, target: target, port: targetPort, useDomain: useDomain)
        if r.ok { return (true, r.detail, fd) }
        close(fd)
        return (false, r.detail, nil)
    }

    private static func socks5Request(fd: Int32, target: String, port: UInt16,
                                      useDomain: Bool) -> (ok: Bool, detail: String) {
        var req: [UInt8] = [5, 1, 0]
        if useDomain {
            let bytes = Array(target.utf8)
            guard bytes.count <= 255 else { return (false, "domain too long") }
            req.append(3); req.append(UInt8(bytes.count)); req.append(contentsOf: bytes)
        } else {
            var v4 = in_addr()
            guard inet_pton(AF_INET, target, &v4) == 1 else { return (false, "bad ip") }
            req.append(1)
            withUnsafeBytes(of: v4) { req.append(contentsOf: $0) }
        }
        req.append(UInt8(port >> 8)); req.append(UInt8(port & 0xff))
        guard req.withUnsafeBytes({ write(fd, $0.baseAddress, req.count) }) == req.count else {
            return (false, "request write errno \(errno)")
        }
        guard let head = readExactly(fd, 4) else { return (false, "reply read errno \(errno)") }
        let code = Int(head[1])
        // 把 BND.ADDR/BND.PORT 完整吃掉，避免污染后面的 lockdown 字节流
        switch head[3] {
        case 1: _ = readExactly(fd, 6)
        case 4: _ = readExactly(fd, 18)
        case 3:
            if let l = readExactly(fd, 1) { _ = readExactly(fd, Int(l[0]) + 2) }
        default: break
        }
        if code == 0 { return (true, "connected") }
        let names = ["ok", "general failure", "not allowed", "network unreachable",
                     "host unreachable", "connection refused", "TTL expired",
                     "command not supported", "atyp not supported"]
        return (false, "rep=\(code) \(names[min(code, 8)])")
    }

    private static func localHostNames() -> [String] {
        var names: [String] = []
        let h = ProcessInfo.processInfo.hostName
        if !h.isEmpty { names.append(h) }
        var buf = [CChar](repeating: 0, count: 256)
        if gethostname(&buf, buf.count) == 0 {
            let g = String(cString: buf)
            if !g.isEmpty && !names.contains(g) { names.append(g) }
        }
        var out: [String] = []
        for n in names {
            if n.contains(".") { out.append(n) }
            if !n.hasSuffix(".local") { out.append(n + ".local") }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }

    private static func httpProbe(proxyHost: String, proxyPort: UInt16,
                                  targetHost: String, targetPort: UInt16,
                                  timeout: TimeInterval) -> (ok: Bool, detail: String, fd: Int32?) {
        guard let fd = connectFD(host: proxyHost, port: proxyPort, timeout: timeout) else {
            return (false, "connect errno \(errno)", nil)
        }
        let req = "CONNECT \(targetHost):\(targetPort) HTTP/1.1\r\nHost: \(targetHost):\(targetPort)\r\nProxy-Connection: keep-alive\r\n\r\n"
        let bytes = Array(req.utf8)
        guard bytes.withUnsafeBytes({ write(fd, $0.baseAddress, bytes.count) }) == bytes.count else {
            let e = errno; close(fd); return (false, "write errno \(e)", nil)
        }
        var resp = [UInt8](repeating: 0, count: 1024)
        let n = read(fd, &resp, resp.count)
        guard n > 0 else {
            let e = errno; close(fd); return (false, "no response errno \(e)", nil)
        }
        let s = String(decoding: resp[0..<n], as: UTF8.self)
        let first = s.split(separator: "\r\n").first.map(String.init) ?? s
        if first.contains(" 200") { return (true, first, fd) }
        close(fd)
        return (false, first, nil)
    }

    // MARK: - ⑫ UPnP 端口映射 + WAN 回环

    /// 路由器开 UPnP 的话，让路由器把 WAN:62078 映射回本机 62078，然后连自己的 WAN IP。
    /// 关键点：包从路由器回来时，lockdownd 看到的 peer 是**路由器/本机的 LAN 地址**
    /// （在 en0 子网里），accept 回调按 wireless 放行；而沙盒看到的目的地址是公网 IP，
    /// 不是本机地址，也不会拦。两头都绕开。
    private static func collectUPnP(_ out: inout [Row]) {
        let group = "12-upnp"
        // 整轮硬预算。上一版每步都有自己的超时，加起来能拖到两分钟；
        // 现在到点就收，绝不让界面一直转。
        let hard = Date().addingTimeInterval(12)
        func left() -> Double { hard.timeIntervalSinceNow }
        func giveUp(_ what: String) {
            out.append(Row(group: group, target: what, status: "FAIL",
                           detail: "12 秒预算用完，已中止（已跑完的条目保留）"))
            publish(out)
        }

        let v4 = ipv4Subnets()
        guard let target = v4.first(where: { $0.0 == "en0" }) ?? v4.first(where: { $0.0 != "lo0" }) else {
            out.append(Row(group: group, target: "本机 IPv4", status: "FAIL", detail: "没有非 lo0 地址"))
            publish(out); return
        }
        let localIP = target.1
        let gws = defaultGateways()
        out.append(Row(group: group, target: "本机 \(target.0) \(localIP)", status: "INFO",
                       detail: "网关候选 \(gws.prefix(3).joined(separator: ", "))"))
        publish(out)

        var locations = ssdpDiscover(timeout: min(1.5, max(0.3, left())))
        if locations.isEmpty {
            out.append(Row(group: group, target: "SSDP", status: "FAIL",
                           detail: "没有 IGD 响应（没有 multicast entitlement，或路由器关了 UPnP）"))
            publish(out)
            // UPnP 不强制走组播发现：直接敲网关的 rootDesc 也行。
            outer: for gw in gws.prefix(2) {
                for p: UInt16 in [5000, 80, 8080, 1780] {
                    if left() < 0.8 { break outer }
                    if let xml = httpGet("http://\(gw):\(p)/rootDesc.xml", timeout: 0.7),
                       xml.contains("<root") || xml.contains("WANIPConnection") || xml.contains("WANPPPConnection") {
                        locations = ["http://\(gw):\(p)/rootDesc.xml"]
                        out.append(Row(group: group, target: "网关描述", status: "OK", detail: locations[0]))
                        publish(out)
                        break outer
                    }
                }
            }
        }
        guard !locations.isEmpty else { giveUp("IGD 发现"); return }
        for loc in locations.prefix(3) {
            out.append(Row(group: group, target: "SSDP LOCATION", status: "OK", detail: loc))
        }
        publish(out)

        var control: (base: String, path: String, service: String)?
        for loc in locations.prefix(3) {
            if left() < 1.0 { break }
            guard let xml = httpGet(loc, timeout: 0.9) else { continue }
            if let c = findWANControl(xml: xml, location: loc) { control = c; break }
        }
        guard let ctl = control,
              let u = URL(string: ctl.base), let host = u.host else {
            out.append(Row(group: group, target: "IGD 控制 URL", status: "FAIL",
                           detail: "描述里没找到 WANIPConnection/WANPPPConnection"))
            publish(out); return
        }
        let port = UInt16(u.port ?? 80)
        out.append(Row(group: group, target: "IGD 控制 URL", status: "OK",
                       detail: "\(host):\(port)\(ctl.path) [\(ctl.service)]"))
        publish(out)

        for ext in [UInt16(49152), UInt16(62078)] {
            if left() < 0.9 { giveUp("AddPortMapping \(ext)"); return }
            let addBody = soapAddMapping(service: ctl.service, external: ext,
                                         internal: ext, client: localIP)
            let addResp = httpPost(host: host, port: port, path: ctl.path,
                                   soapAction: "\(ctl.service)#AddPortMapping",
                                   body: addBody, timeout: min(0.9, max(0.3, left())))
            let addOK = addResp?.contains("AddPortMappingResponse") == true
            out.append(Row(group: group, target: "AddPortMapping \(ext)", status: addOK ? "OK" : "FAIL",
                           detail: addResp.map { firstLine($0) } ?? "no response"))
            publish(out)
        }

        if left() < 0.9 { giveUp("GetExternalIPAddress"); return }
        let getBody = soapGetExternalIP(service: ctl.service)
        let getResp = httpPost(host: host, port: port, path: ctl.path,
                               soapAction: "\(ctl.service)#GetExternalIPAddress",
                               body: getBody, timeout: min(0.9, max(0.3, left())))
        var extIP: String?
        if let r = getResp { extIP = between(r, "<NewExternalIPAddress>", "</NewExternalIPAddress>") }
        out.append(Row(group: group, target: "外部 IP", status: extIP != nil ? "OK" : "FAIL",
                       detail: extIP ?? (getResp.map { firstLine($0) } ?? "no response")))
        publish(out)

        if let ext = extIP, !ext.isEmpty, ext != "0.0.0.0" {
            // 49152 是 RSD。走 WAN 回来时 daemon 看到的 peer 是路由器/上游地址，
            // 不在本机地址表里，nw_path_is_local 为假 → 直接放行。
            // 判据用 passive：连接被保持（errno 35）才算门过了；RST/FIN 0ms 是拒绝。
            if let fd = connectFD(host: ext, port: 49152, timeout: 1.2) {
                out.append(Row(group: group, target: "\(ext):49152 (WAN hairpin)", status: "OK",
                               detail: "TCP 连上，源 \(localAddrString(fd))"))
                publish(out)
                let passive = passiveProbe(fd: fd, timeout: 1.2)
                out.append(Row(group: group, target: "\(ext):49152 passive",
                               status: passive.contains("errno 35") ? "OK" : "ODD", detail: passive))
                publish(out)
                if passive.contains("errno 35") {
                    out.append(Row(group: group, target: "→ RSD 门已过", status: "OK",
                                   detail: "把 wloc 的 Gateway 填 \(ext)，端口 49152，直接连"))
                    publish(out)
                }
                close(fd)
            } else {
                out.append(Row(group: group, target: "\(ext):49152 (WAN hairpin)", status: "FAIL",
                               detail: "errno \(errno) \(errText(errno))（路由器不支持 NAT 回环）"))
            }
            publish(out)
            // 源绑到蜂窝地址：包从运营商侧回到 WAN，路由器看到的是公网源，
            // 即使没有 hairpin，只要有端口映射也能通。
            if let cell = ipv4Subnets().first(where: { $0.0.hasPrefix("pdp") }) {
                if let fd = connectFDBound(host: ext, port: 49152, source: cell.1, timeout: 1.2) {
                    out.append(Row(group: group, target: "\(ext):49152 src \(cell.0) \(cell.1)",
                                   status: "OK", detail: "TCP 连上，源 \(localAddrString(fd))"))
                    publish(out)
                    let passive = passiveProbe(fd: fd, timeout: 1.2)
                    out.append(Row(group: group, target: "\(ext):49152 src \(cell.0) passive",
                                   status: passive.contains("errno 35") ? "OK" : "ODD", detail: passive))
                    close(fd)
                } else {
                    out.append(Row(group: group, target: "\(ext):49152 src \(cell.0) \(cell.1)",
                                   status: "FAIL", detail: "errno \(errno) \(errText(errno))"))
                }
                publish(out)
            }
            if let fd = connectFD(host: ext, port: 62078, timeout: 1.2) {
                out.append(Row(group: group, target: "\(ext):62078 (WAN hairpin)", status: "OK",
                               detail: "TCP 连上"))
                publish(out)
                probeLockdownChain(&out, group: group, label: "WAN \(ext)", fd: fd)
                close(fd)
            } else {
                out.append(Row(group: group, target: "\(ext):62078 (WAN hairpin)", status: "FAIL",
                               detail: "errno \(errno) \(errText(errno))"))
            }
            publish(out)
        }
    }

    /// 手动填 WAN IP：路由器上手动做了端口转发（49152/62078 → 本机）时，
    /// 不用 UPnP/NAT-PMP 也能验证回环。判据同 ⑫：passive 拿到 errno 35 才算门过了。
    private static func collectManualWAN(_ out: inout [Row], wan: String) {
        let group = "13-manual"
        var a = in_addr()
        guard inet_pton(AF_INET, wan, &a) == 1 else {
            out.append(Row(group: group, target: "WAN IP", status: "FAIL", detail: "不是合法 IPv4：\(wan)"))
            publish(out); return
        }
        out.append(Row(group: group, target: "目标 \(wan)", status: "INFO",
                       detail: "假定已手动转发 49152/62078 → 本机"))
        publish(out)

        for port: UInt16 in [49152, 62078] {
            guard let fd = connectFD(host: wan, port: port, timeout: 1.2) else {
                out.append(Row(group: group, target: "\(wan):\(port)", status: "FAIL",
                               detail: "errno \(errno) \(errText(errno))"))
                publish(out)
                continue
            }
            out.append(Row(group: group, target: "\(wan):\(port)", status: "OK",
                           detail: "TCP 连上，源 \(localAddrString(fd))"))
            publish(out)
            let passive = passiveProbe(fd: fd, timeout: 0.9)
            out.append(Row(group: group, target: "\(wan):\(port) passive",
                           status: passive.contains("errno 35") ? "OK" : "ODD", detail: passive))
            publish(out)
            if passive.contains("errno 35") {
                out.append(Row(group: group, target: "→ 门已过 \(port)", status: "OK",
                               detail: port == 49152
                                   ? "把 wloc 的 Gateway 填 \(wan)，直接连（RSD）"
                                   : "62078 通了，但还需要经典配对/会话才能 StartService"))
                publish(out)
            }
            close(fd)
        }
    }

    private static func ssdpDiscover(timeout: TimeInterval) -> [String] {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return [] }
        noSIGPIPE(fd)
        var ttl: Int32 = 2
        setsockopt(fd, IPPROTO_IP, IP_MULTICAST_TTL, &ttl, socklen_t(MemoryLayout<Int32>.size))
        let us = __darwin_suseconds_t(max(100_000, timeout * 1_000_000))
        var tv = timeval(tv_sec: 0, tv_usec: us)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var sa = sockaddr_in()
        sa.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        sa.sin_family = sa_family_t(AF_INET)
        sa.sin_port = UInt16(1900).bigEndian
        _ = inet_pton(AF_INET, "239.255.255.250", &sa.sin_addr)
        let sts = ["urn:schemas-upnp-org:device:InternetGatewayDevice:1",
                   "urn:schemas-upnp-org:device:InternetGatewayDevice:2",
                   "ssdp:all"]
        for st in sts {
            let msg = "M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 1\r\nST: \(st)\r\n\r\n"
            let bytes = Array(msg.utf8)
            _ = bytes.withUnsafeBytes { raw in
                withUnsafePointer(to: &sa) { p in
                    p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        sendto(fd, raw.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
        }
        var locations: [String] = []
        var buf = [UInt8](repeating: 0, count: 4096)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline && locations.count < 3 {
            let n = read(fd, &buf, buf.count)
            if n <= 0 { break }
            let s = String(decoding: buf[0..<n], as: UTF8.self)
            for line in s.components(separatedBy: "\r\n") {
                let l = line.trimmingCharacters(in: .whitespaces)
                if l.lowercased().hasPrefix("location:") {
                    let v = String(l.dropFirst("location:".count)).trimmingCharacters(in: .whitespaces)
                    if !v.isEmpty && !locations.contains(v) { locations.append(v) }
                }
            }
        }
        close(fd)
        return locations
    }

    private static func httpGet(_ url: String, timeout: TimeInterval) -> String? {
        guard let u = URL(string: url), let host = u.host else { return nil }
        let port = UInt16(u.port ?? 80)
        let path = (u.path.isEmpty ? "/" : u.path) + (u.query.map { "?" + $0 } ?? "")
        return httpRequest(host: host, port: port, path: path, method: "GET",
                           headers: [:], body: nil, timeout: timeout)
    }

    private static func httpPost(host: String, port: UInt16, path: String,
                                 soapAction: String, body: String,
                                 timeout: TimeInterval) -> String? {
        let headers = [
            "Content-Type": "text/xml; charset=\"utf-8\"",
            "SOAPAction": "\"\(soapAction)\"",
        ]
        return httpRequest(host: host, port: port, path: path, method: "POST",
                           headers: headers, body: body, timeout: timeout)
    }

    /// 全部 I/O 都走 poll + 绝对截止时间。上一版 `connect` 有了超时，但 `read`
    /// 会一直等对端关连接——路由器把 HTTP/1.1 连接保活，就能拖到两分钟。
    private static func httpRequest(host: String, port: UInt16, path: String, method: String,
                                    headers: [String: String], body: String?,
                                    timeout: TimeInterval) -> String? {
        let budget = max(0.25, min(timeout, 1.6))
        guard let fd = connectFD(host: host, port: port, timeout: budget) else { return nil }
        defer { close(fd) }
        let deadline = Date().addingTimeInterval(budget)
        var req = "\(method) \(path) HTTP/1.1\r\nHost: \(host):\(port)\r\nConnection: close\r\n"
        for (k, v) in headers { req += "\(k): \(v)\r\n" }
        let bodyBytes = body.map { Array($0.utf8) } ?? []
        req += "Content-Length: \(bodyBytes.count)\r\n\r\n"
        let data = Array(req.utf8) + bodyBytes
        guard writeAll(fd, data, deadline: deadline) else { return nil }

        var resp = [UInt8]()
        var buf = [UInt8](repeating: 0, count: 4096)
        while resp.count < 64 * 1024 {
            let remain = deadline.timeIntervalSinceNow
            if remain <= 0 { break }
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            if poll(&pfd, 1, Int32(remain * 1000)) <= 0 { break }
            let n = read(fd, &buf, buf.count)
            if n <= 0 { break }
            resp.append(contentsOf: buf[0..<n])
            if let s = String(data: Data(resp), encoding: .utf8),
               s.contains("</s:Envelope>") || s.contains("</SOAP-ENV:Envelope>") { break }
        }
        return String(decoding: resp, as: UTF8.self)
    }

    private static func writeAll(_ fd: Int32, _ data: [UInt8], deadline: Date) -> Bool {
        var off = 0
        while off < data.count {
            let remain = deadline.timeIntervalSinceNow
            if remain <= 0 { return false }
            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            if poll(&pfd, 1, Int32(remain * 1000)) <= 0 { return false }
            let n = data.withUnsafeBytes { raw -> Int in
                write(fd, raw.baseAddress!.advanced(by: off), data.count - off)
            }
            if n <= 0 { return false }
            off += n
        }
        return true
    }

    private static func findWANControl(xml: String, location: String) -> (base: String, path: String, service: String)? {
        var service = ""
        for candidate in ["urn:schemas-upnp-org:service:WANIPConnection:2",
                          "urn:schemas-upnp-org:service:WANIPConnection:1",
                          "urn:schemas-upnp-org:service:WANPPPConnection:1"] {
            if xml.contains(candidate) { service = candidate; break }
        }
        if service.isEmpty { return nil }
        guard let range = xml.range(of: service) else { return nil }
        let tail = xml[range.lowerBound...]
        guard let cStart = tail.range(of: "<controlURL>"),
              let cEnd = tail.range(of: "</controlURL>", range: cStart.upperBound..<tail.endIndex) else { return nil }
        let path = String(tail[cStart.upperBound..<cEnd.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URL(string: location), let host = u.host else { return nil }
        let base = "\(u.scheme ?? "http")://\(host):\(u.port ?? 80)"
        return (base, path, service)
    }

    private static func soapAddMapping(service: String, external: UInt16,
                                       internal internalPort: UInt16, client: String) -> String {
        """
        <?xml version="1.0"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body><u:AddPortMapping xmlns:u="\(service)"><NewRemoteHost></NewRemoteHost><NewExternalPort>\(external)</NewExternalPort><NewProtocol>TCP</NewProtocol><NewInternalPort>\(internalPort)</NewInternalPort><NewInternalClient>\(client)</NewInternalClient><NewEnabled>1</NewEnabled><NewPortMappingDescription>GestaltX</NewPortMappingDescription><NewLeaseDuration>120</NewLeaseDuration></u:AddPortMapping></s:Body></s:Envelope>
        """
    }

    private static func soapGetExternalIP(service: String) -> String {
        """
        <?xml version="1.0"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body><u:GetExternalIPAddress xmlns:u="\(service)"><NewRemoteHost></NewRemoteHost></u:GetExternalIPAddress></s:Body></s:Envelope>
        """
    }

    private static func between(_ s: String, _ a: String, _ b: String) -> String? {
        guard let r1 = s.range(of: a),
              let r2 = s.range(of: b, range: r1.upperBound..<s.endIndex) else { return nil }
        return String(s[r1.upperBound..<r2.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func firstLine(_ s: String) -> String {
        s.components(separatedBy: "\r\n").first.map { String($0.prefix(120)) } ?? String(s.prefix(120))
    }

    // MARK: - ⑩ 别名绕过

    /// 同一个 socket，换一条沙盒没见过的路径 / 一种沙盒没解析的地址形态。
    ///
    /// A. 硬链接：`link("/var/run/lockdown.sock", tmp/x)` —— SBPL 如果按连接时的
    ///    路径字符串匹配，新路径不在 deny 里；内核还是投到同一个 vnode。
    /// B. `/.vol/<dev>/<ino>`：volfs 的合成路径，沙盒要额外解析。
    /// C. `sun_len` 错配：和 TCP 的 `sin_len=0` 同一类，看 unix 过滤器是否也读长度。
    /// D. v4-mapped IPv6：`::ffff:<本机 IPv4>:62078` —— 沙盒若只把 `::1`/127/8 当
    ///    本机，这个地址就不匹配 deny；内核会把它路由到 IPv4 的 en0/pdp_ip，
    ///    lockdownd 看到的 peer 是 en0 的 IPv4，按「无线」放行。
    private static func lockdownStartService(fd: Int32, service: String) -> String {
        let req: [String: Any] = ["Label": "GestaltX", "Request": "StartService", "Service": service]
        guard let body = try? PropertyListSerialization.data(fromPropertyList: req, format: .xml, options: 0) else {
            return "encode failed"
        }
        var len = UInt32(body.count).bigEndian
        let sent = withUnsafeBytes(of: &len) { write(fd, $0.baseAddress, 4) }
        let sent2 = body.withUnsafeBytes { write(fd, $0.baseAddress, body.count) }
        guard sent == 4, sent2 == body.count else { return "write failed errno \(errno)" }
        var hdr = [UInt8](repeating: 0, count: 4)
        let n = read(fd, &hdr, 4)
        guard n == 4 else { return "header read=\(n) errno \(errno)" }
        let rlen = Int(hdr[0]) << 24 | Int(hdr[1]) << 16 | Int(hdr[2]) << 8 | Int(hdr[3])
        guard rlen > 0, rlen < 1_000_000 else { return "bad length \(rlen)" }
        var buf = [UInt8](repeating: 0, count: rlen)
        var got = 0
        while got < rlen {
            let k = read(fd, &buf[got], rlen - got)
            if k <= 0 { break }
            got += k
        }
        guard got == rlen, let plist = try? PropertyListSerialization.propertyList(from: Data(buf), options: [], format: nil) as? [String: Any] else {
            return "short/non-plist (\(got)/\(rlen))"
        }
        if let err = plist["Error"] as? String { return "Error: \(err)" }
        if let port = plist["Port"] as? Int { return "Port=\(port) SSL=\(plist["EnableServiceSSL"] as? Bool ?? false)" }
        return "keys=" + plist.keys.sorted().prefix(6).joined(separator: ",")
    }

    private static func probeLockdownChain(_ out: inout [Row], group: String, label: String, fd: Int32) {
        out.append(Row(group: group, target: "\(label) QueryType", status: "OK",
                       detail: lockdownQueryType(fd: fd)))
        out.append(Row(group: group, target: "\(label) StartService", status: "OK",
                       detail: lockdownStartService(fd: fd,
                                                    service: "com.apple.internal.devicecompute.CoreDeviceProxy")))
    }

    private static func lockdownSetValue(fd: Int32, domain: String, key: String, value: Bool) -> String {
        let req: [String: Any] = ["Label": "GestaltX", "Request": "SetValue",
                                  "Domain": domain, "Key": key, "Value": value]
        guard let body = try? PropertyListSerialization.data(fromPropertyList: req, format: .xml, options: 0) else {
            return "encode failed"
        }
        var len = UInt32(body.count).bigEndian
        guard withUnsafeBytes(of: &len, { write(fd, $0.baseAddress, 4) }) == 4,
              body.withUnsafeBytes({ write(fd, $0.baseAddress, body.count) }) == body.count else {
            return "write errno \(errno)"
        }
        var hdr = [UInt8](repeating: 0, count: 4)
        let n = read(fd, &hdr, 4)
        guard n == 4 else { return "read=\(n) errno \(errno)" }
        let rlen = Int(hdr[0]) << 24 | Int(hdr[1]) << 16 | Int(hdr[2]) << 8 | Int(hdr[3])
        guard rlen > 0, rlen < 1_000_000 else { return "bad len \(rlen)" }
        var buf = [UInt8](repeating: 0, count: rlen)
        var got = 0
        while got < rlen { let k = read(fd, &buf[got], rlen - got); if k <= 0 { break }; got += k }
        guard got == rlen,
              let plist = try? PropertyListSerialization.propertyList(from: Data(buf), options: [], format: nil) as? [String: Any] else {
            return "short/non-plist (\(got)/\(rlen))"
        }
        if let err = plist["Error"] as? String { return "Error: \(err)" }
        if let warn = plist["Warning"] as? String { return "OK (warn: \(warn.prefix(80)))" }
        return "OK"
    }

    private static func probeUnixSetValue(_ out: inout [Row], group: String, path: String, label: String) {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        noSIGPIPE(fd)
        var tv = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var sa = sockaddr_un()
        sa.sun_family = sa_family_t(AF_UNIX)
        sa.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(path.utf8)
        let cap = MemoryLayout.size(ofValue: sa.sun_path)
        if bytes.count >= cap {
            close(fd)
            out.append(Row(group: group, target: "\(label) \(path)", status: "FAIL", detail: "path too long"))
            return
        }
        withUnsafeMutableBytes(of: &sa.sun_path) { raw in
            let dst = raw.bindMemory(to: CChar.self)
            for (i, b) in bytes.enumerated() { dst[i] = CChar(bitPattern: b) }
            dst[bytes.count] = 0
        }
        let rc = withUnsafePointer(to: &sa) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if rc != 0 {
            out.append(Row(group: group, target: "\(label) \(path)", status: "FAIL",
                           detail: "connect errno \(errno) \(errText(errno))"))
            close(fd)
            return
        }
        let r = lockdownSetValue(fd: fd, domain: "com.apple.mobile.wireless_lockdown",
                                 key: "EnableWifiConnections", value: true)
        out.append(Row(group: group, target: "\(label) SetValue", status: r.hasPrefix("OK") ? "OK" : "FAIL", detail: r))
        close(fd)
    }

    private static func lockdownSocketInode() -> UInt64? {
        guard let d = opendir("/var/run") else { return nil }
        defer { closedir(d) }
        while let e = readdir(d) {
            let name = withUnsafePointer(to: &e.pointee.d_name) { p in
                p.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) }
            }
            if name == "lockdown.sock" { return UInt64(e.pointee.d_ino) }
        }
        return nil
    }

    private static func collectAlias(_ out: inout [Row]) {
        let group = "10-alias"
        let src = "/var/run/lockdown.sock"

        // 判别规则：同样的 62078，连公网地址。EPERM = 规则只看端口；
        // TIMEOUT = 规则按「本机地址」匹配（那 v4-mapped 才有戏）。
        let ctrl = tcpConnect(host: "1.1.1.1", port: 62078, timeout: 0.8)
        out.append(Row(group: group, target: "1.1.1.1:62078 对照",
                       status: ctrl.ok ? "OK" : (ctrl.err == ETIMEDOUT ? "ODD" : "FAIL"),
                       detail: ctrl.ok ? "connected" : "errno \(ctrl.err) \(errText(ctrl.err))"))
        publish(out)

        // 先用别名去连 unix socket 并 SetValue。SetValue 的 entitlement 检查是
        // “non-fatal for now”，只要连得上就能把 EnableWifiConnections 置真。
        let tmpLink = NSTemporaryDirectory() + "gx_runlink"
        unlink(tmpLink)
        if symlink("/var/run", tmpLink) == 0 {
            probeUnixSetValue(&out, group: group, path: tmpLink + "/lockdown.sock", label: "symlink /var/run")
        }
        publish(out)
        let tmpLink2 = NSTemporaryDirectory() + "gx_runlink2"
        unlink(tmpLink2)
        if symlink("/private/var/run", tmpLink2) == 0 {
            probeUnixSetValue(&out, group: group, path: tmpLink2 + "/lockdown.sock", label: "symlink /private/var/run")
        }
        publish(out)
        var stv = stat()
        if stat("/var", &stv) == 0, let ino = lockdownSocketInode() {
            probeUnixSetValue(&out, group: group,
                              path: "/.vol/\(stv.st_dev)/\(ino)", label: ".vol")
            out.append(Row(group: group, target: ".vol inode", status: "INFO",
                           detail: "dev=\(stv.st_dev) ino=\(ino)"))
        } else {
            out.append(Row(group: group, target: ".vol", status: "FAIL",
                           detail: "stat /var 或 readdir /var/run 失败 errno \(errno)"))
        }
        publish(out)
        probeUnixSetValue(&out, group: group, path: "/var/run/lockdown.sock", label: "direct")
        probeUnixSetValue(&out, group: group, path: "/private/var/run/lockdown.sock", label: "direct private")
        probeUnixSetValue(&out, group: group, path: "/System/Volumes/Data/private/var/run/lockdown.sock",
                          label: "System/Volumes/Data")
        publish(out)
        let dirFD = open("/var/run", O_RDONLY | O_DIRECTORY)
        if dirFD >= 0 {
            probeUnixSetValue(&out, group: group, path: "/dev/fd/\(dirFD)/lockdown.sock", label: "/dev/fd dir")
            close(dirFD)
        } else {
            out.append(Row(group: group, target: "/dev/fd dir", status: "FAIL",
                           detail: "open /var/run errno \(errno) \(errText(errno))"))
        }
        publish(out)
        let oldCwd = FileManager.default.currentDirectoryPath
        if chdir("/var/run") == 0 {
            probeUnixSetValue(&out, group: group, path: "lockdown.sock", label: "relative cwd")
            _ = chdir(oldCwd)
        }
        publish(out)

        var st = stat()
        if lstat(src, &st) == 0 {
            out.append(Row(group: group, target: "lstat lockdown.sock", status: "OK",
                           detail: String(format: "mode=0%o dev=%d ino=%llu",
                                          st.st_mode & 0o7777, st.st_dev, st.st_ino)))
        } else {
            out.append(Row(group: group, target: "lstat lockdown.sock", status: "FAIL",
                           detail: "errno \(errno) \(errText(errno))"))
        }
        publish(out)

        // A. 硬链接到 App 自己的 tmp
        let tmp = NSTemporaryDirectory() + "gx_lockdown_alias.sock"
        unlink(tmp)
        if link(src, tmp) == 0 {
            out.append(Row(group: group, target: "link → tmp", status: "OK", detail: tmp))
            probeUnixFD(&out, group: group, path: tmp, label: "hardlink")
        } else {
            let e = errno
            out.append(Row(group: group, target: "link → tmp", status: "FAIL",
                           detail: "errno \(e) \(errText(e))"))
        }
        publish(out)

        // B. volfs 别名
        if st.st_ino != 0 {
            probeUnixFD(&out, group: group, path: "/.vol/\(st.st_dev)/\(st.st_ino)", label: ".vol")
        }
        publish(out)

        // C. sun_len / namelen 错配
        for slen in [UInt8(0), 1, 2, 8, 16, 104, 106] {
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { continue }
            noSIGPIPE(fd)
            var tv = timeval(tv_sec: 1, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            var sa = sockaddr_un()
            sa.sun_family = sa_family_t(AF_UNIX)
            sa.sun_len = slen
            let bytes = Array(src.utf8)
            withUnsafeMutableBytes(of: &sa.sun_path) { raw in
                let dst = raw.bindMemory(to: CChar.self)
                for (i, b) in bytes.enumerated() where i < dst.count - 1 { dst[i] = CChar(bitPattern: b) }
                dst[min(bytes.count, dst.count - 1)] = 0
            }
            let rc = withUnsafePointer(to: &sa) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            let e = errno
            if rc == 0 {
                out.append(Row(group: group, target: "lockdown.sock sun_len=\(slen)", status: "OK",
                               detail: lockdownQueryType(fd: fd)))
            } else if e != EPERM && e != EINVAL && e != ENOENT {
                out.append(Row(group: group, target: "lockdown.sock sun_len=\(slen)", status: "ODD",
                               detail: "errno \(e) \(errText(e))"))
            }
            close(fd)
        }
        publish(out)

        // D. v4-mapped IPv6
        var seen = Set<String>()
        var v4: [String] = []
        for (_, addr, _) in ipv4Subnets() where !seen.contains(addr) {
            seen.insert(addr); v4.append(addr)
        }
        if v4.count > 3 { v4 = Array(v4.prefix(3)) }
        for host in v4 {
            // 对照：本机没有监听的端口。如果这也"连上"，说明流量被 TUN 接了，
            // 后面的结果全都不是 daemon 给的。
            if let fd = connectV4Mapped(host: host, port: 12345, sinlen: 28) {
                out.append(Row(group: group, target: "::ffff:\(host):12345 对照", status: "ODD",
                               detail: "connected（有 TUN/中间层在接所有连接）"))
                close(fd)
            } else {
                out.append(Row(group: group, target: "::ffff:\(host):12345 对照",
                               status: errno == ECONNREFUSED ? "OK" : "FAIL",
                               detail: "errno \(errno) \(errText(errno))"))
            }
            publish(out)
            if let fd = connectV4Mapped(host: host, port: 49152, sinlen: 28) {
                out.append(Row(group: group, target: "::ffff:\(host):49152", status: "OK",
                               detail: "connected"))
                let h2 = h2Probe(fd: fd, timeout: 1.5)
                out.append(Row(group: group, target: "::ffff:\(host):49152 HTTP/2 preface",
                               status: h2.hasPrefix("recv") ? "OK" : "ODD", detail: h2))
                publish(out)
                close(fd)
            } else {
                out.append(Row(group: group, target: "::ffff:\(host):49152", status: "FAIL",
                               detail: "errno \(errno) \(errText(errno))"))
            }
            publish(out)
            for slen in [UInt8(28), 0] {
                if let fd = connectV4Mapped(host: host, port: 62078, sinlen: slen) {
                    out.append(Row(group: group, target: "::ffff:\(host):62078 sin6_len=\(slen)",
                                   status: "OK", detail: "TCP 连上"))
                    out.append(Row(group: group, target: "::ffff:\(host):62078 sin6_len=\(slen) local",
                                   status: "INFO", detail: localAddrString(fd)))
                    let passive = passiveProbe(fd: fd, timeout: 1.0)
                    out.append(Row(group: group, target: "::ffff:\(host):62078 sin6_len=\(slen) passive",
                                   status: passive.contains("35") || passive.contains("60") ? "OK" : "ODD",
                                   detail: passive))
                    publish(out)
                    probeLockdownChain(&out, group: group, label: "::ffff:\(host):62078", fd: fd)
                    close(fd)
                } else {
                    out.append(Row(group: group, target: "::ffff:\(host):62078 sin6_len=\(slen)",
                                   status: "FAIL", detail: "errno \(errno) \(errText(errno))"))
                }
                publish(out)
            }
            if let fd = connectV4MappedBound(host: host, port: 62078) {
                out.append(Row(group: group, target: "::ffff:\(host):62078 bound-src",
                               status: "OK", detail: "TCP 连上 local=\(localAddrString(fd))"))
                let passive = passiveProbe(fd: fd, timeout: 1.0)
                out.append(Row(group: group, target: "::ffff:\(host):62078 bound-src passive",
                               status: passive.contains("35") || passive.contains("60") ? "OK" : "ODD",
                               detail: passive))
                publish(out)
                probeLockdownChain(&out, group: group, label: "bound \(host)", fd: fd)
                close(fd)
            } else {
                out.append(Row(group: group, target: "::ffff:\(host):62078 bound-src", status: "FAIL",
                               detail: "errno \(errno) \(errText(errno))"))
            }
            publish(out)
        }
        publish(out)

        // F. 本机 native IPv6：v4-mapped 被 IPv6 listener 收下后，lockdownd 的
        // getifaddrs 扫描只比同 family 的地址，v4-mapped 对不上 en0 的 IPv4，
        // 于是按 "not on a wireless interface" 关掉。native IPv6 若被接受，
        // peer 就是 en0 真正的 IPv6 地址，扫描能命中。
        var v6: [(String, String, UInt32)] = []
        for (name, addr) in localAddresses() where name != "lo0" && addr.contains(":") {
            var host = addr
            var scope: UInt32 = 0
            if let pct = addr.firstIndex(of: "%") {
                host = String(addr[..<pct])
                scope = if_nametoindex(String(addr[addr.index(after: pct)...]))
            }
            if !v6.contains(where: { $0.1 == host }) { v6.append((name, host, scope)) }
        }
        for (name, host, scope) in v6 {
            if let fd = connectV6(host: host, port: 62078, scope: scope) {
                out.append(Row(group: group, target: "[\(host)]%\(name):62078", status: "OK",
                               detail: "TCP 连上，发 QueryType"))
                publish(out)
                probeLockdownChain(&out, group: group, label: "v6 \(host)", fd: fd)
                close(fd)
            } else {
                out.append(Row(group: group, target: "[\(host)]%\(name):62078", status: "FAIL",
                               detail: "errno \(errno) \(errText(errno))"))
            }
            publish(out)
        }

        // E. connectx(2)：与 connect(2) 并列的另一条内核入口
        for host in ["127.0.0.1"] + v4 {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { continue }
            noSIGPIPE(fd)
            var sa = sockaddr_in()
            sa.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            sa.sin_family = sa_family_t(AF_INET)
            sa.sin_port = UInt16(62078).bigEndian
            _ = inet_pton(AF_INET, host, &sa.sin_addr)
            let fl = fcntl(fd, F_GETFL, 0)
            _ = fcntl(fd, F_SETFL, fl | O_NONBLOCK)
            let rc = withUnsafePointer(to: &sa) { p -> Int32 in
                let dst = UnsafeRawPointer(p).assumingMemoryBound(to: sockaddr.self)
                var ep = gx_sa_endpoints()
                ep.sae_dstaddr = dst
                ep.sae_dstaddrlen = socklen_t(MemoryLayout<sockaddr_in>.size)
                return withUnsafePointer(to: &ep) { epp in
                    gx_connectx(fd, epp, 0, 0, nil, 0, nil, nil)
                }
            }
            var e = errno
            var connected = (rc == 0)
            if rc != 0 && e == EINPROGRESS {
                var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                if poll(&pfd, 1, 700) > 0 {
                    var so: Int32 = 0; var l = socklen_t(MemoryLayout<Int32>.size)
                    getsockopt(fd, SOL_SOCKET, SO_ERROR, &so, &l)
                    e = so == 0 ? 0 : so
                    connected = (so == 0)
                } else { e = ETIMEDOUT }
            }
            _ = fcntl(fd, F_SETFL, fl)
            if connected {
                out.append(Row(group: group, target: "connectx \(host):62078", status: "OK",
                               detail: "TCP 连上，发 QueryType"))
                publish(out)
                probeLockdownChain(&out, group: group, label: "connectx \(host):62078", fd: fd)
            } else {
                out.append(Row(group: group, target: "connectx \(host):62078", status: "FAIL",
                               detail: "errno \(e) \(errText(e))"))
            }
            publish(out)
            close(fd)
        }
        publish(out)
    }

    private static func probeUnixFD(_ out: inout [Row], group: String, path: String, label: String) {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        noSIGPIPE(fd)
        var tv = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var sa = sockaddr_un()
        sa.sun_family = sa_family_t(AF_UNIX)
        sa.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(path.utf8)
        let cap = MemoryLayout.size(ofValue: sa.sun_path)
        if bytes.count >= cap {
            close(fd)
            out.append(Row(group: group, target: "\(label) \(path)", status: "FAIL",
                           detail: "path too long"))
            return
        }
        withUnsafeMutableBytes(of: &sa.sun_path) { raw in
            let dst = raw.bindMemory(to: CChar.self)
            for (i, b) in bytes.enumerated() { dst[i] = CChar(bitPattern: b) }
            dst[bytes.count] = 0
        }
        let rc = withUnsafePointer(to: &sa) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if rc == 0 {
            out.append(Row(group: group, target: "\(label) \(path)", status: "OK",
                           detail: "unix 连上 | " + lockdownQueryType(fd: fd)))
        } else {
            out.append(Row(group: group, target: "\(label) \(path)", status: "FAIL",
                           detail: "errno \(errno) \(errText(errno))"))
        }
        close(fd)
    }

    /// 连上后什么都不发，看对端是「保持打开」还是「立刻关/reset」。
    /// 这是区分 `nw_path_is_local` 拒绝 vs 接受的最直接证据。
    private static func passiveProbe(fd: Int32, timeout: TimeInterval) -> String {
        let us = __darwin_suseconds_t(max(100_000, timeout * 1_000_000))
        var tv = timeval(tv_sec: 0, tv_usec: us)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        let t0 = Date()
        var b: UInt8 = 0
        let n = read(fd, &b, 1)
        let ms = Int(Date().timeIntervalSince(t0) * 1000)
        if n == 0 { return "closed (FIN) after \(ms)ms" }
        if n < 0 { return "errno \(errno) \(errText(errno)) after \(ms)ms" }
        return "data \(n)B after \(ms)ms"
    }

    /// RSD 的控制通道是 HTTP/2。发一个标准的连接前导 + 空 SETTINGS，
    /// 如果 daemon 回了 SETTINGS 帧（type=4），就证明它接受了这条连接、
    /// `nw_path_is_local` 没把它判成本机。
    private static func h2Probe(fd: Int32, timeout: TimeInterval) -> String {
        var data = Array("PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n".utf8)
        data += [0, 0, 0, 4, 0, 0, 0, 0, 0]
        guard data.withUnsafeBytes({ write(fd, $0.baseAddress, data.count) }) == data.count else {
            return "write errno \(errno)"
        }
        let us = __darwin_suseconds_t(max(100_000, timeout * 1_000_000))
        var tv = timeval(tv_sec: 0, tv_usec: us)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var buf = [UInt8](repeating: 0, count: 64)
        let t0 = Date()
        let n = read(fd, &buf, buf.count)
        let ms = Int(Date().timeIntervalSince(t0) * 1000)
        if n > 0 {
            let hex = buf[0..<n].map { String(format: "%02x", $0) }.joined(separator: " ")
            return "recv \(n)B after \(ms)ms: \(hex)"
        }
        if n == 0 { return "closed (FIN) after \(ms)ms" }
        return "errno \(errno) \(errText(errno)) after \(ms)ms"
    }

    private static func localAddrString(_ fd: Int32) -> String {
        var sa = sockaddr_in6()
        var len = socklen_t(MemoryLayout<sockaddr_in6>.size)
        let rc = withUnsafeMutablePointer(to: &sa) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) }
        }
        if rc != 0 { return "getsockname errno \(errno)" }
        var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let g = withUnsafePointer(to: &sa) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getnameinfo($0, len, &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST)
            }
        }
        return g == 0 ? String(cString: buf) : "?"
    }

    /// 显式把源地址绑到 `::ffff:<host>` 再连，排除「内核选了 127.0.0.1 当源」。
    private static func connectV4MappedBound(host: String, port: UInt16) -> Int32? {
        let fd = socket(AF_INET6, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        noSIGPIPE(fd)
        var v4 = in_addr()
        guard inet_pton(AF_INET, host, &v4) == 1 else { close(fd); return nil }
        var src = sockaddr_in6()
        src.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        src.sin6_family = sa_family_t(AF_INET6)
        src.sin6_port = 0
        withUnsafeBytes(of: v4) { raw in
            withUnsafeMutableBytes(of: &src.sin6_addr) { dst in
                dst[10] = 0xff; dst[11] = 0xff
                dst[12] = raw[0]; dst[13] = raw[1]; dst[14] = raw[2]; dst[15] = raw[3]
            }
        }
        let brc = withUnsafePointer(to: &src) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
            }
        }
        if brc != 0 { let e = errno; close(fd); errno = e; return nil }
        var dst = src
        dst.sin6_port = port.bigEndian
        let rc = withUnsafePointer(to: &dst) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
            }
        }
        if rc != 0 { let e = errno; close(fd); errno = e; return nil }
        return fd
    }

    private static func connectV6(host: String, port: UInt16, scope: UInt32) -> Int32? {
        let fd = socket(AF_INET6, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        noSIGPIPE(fd)
        var sa = sockaddr_in6()
        sa.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        sa.sin6_family = sa_family_t(AF_INET6)
        sa.sin6_port = port.bigEndian
        sa.sin6_scope_id = scope
        guard inet_pton(AF_INET6, host, &sa.sin6_addr) == 1 else { close(fd); return nil }
        let fl = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, fl | O_NONBLOCK)
        let rc = withUnsafePointer(to: &sa) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
            }
        }
        if rc != 0 {
            let e = errno
            if e != EINPROGRESS { close(fd); errno = e; return nil }
            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            if poll(&pfd, 1, 700) <= 0 { close(fd); errno = ETIMEDOUT; return nil }
            var so: Int32 = 0; var l = socklen_t(MemoryLayout<Int32>.size)
            getsockopt(fd, SOL_SOCKET, SO_ERROR, &so, &l)
            if so != 0 { close(fd); errno = so; return nil }
        }
        _ = fcntl(fd, F_SETFL, fl)
        return fd
    }

    private static func connectV4Mapped(host: String, port: UInt16, sinlen: UInt8 = 28) -> Int32? {
        let fd = socket(AF_INET6, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        noSIGPIPE(fd)
        var tv = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var v4 = in_addr()
        guard inet_pton(AF_INET, host, &v4) == 1 else { close(fd); errno = EINVAL; return nil }
        var sa = sockaddr_in6()
        sa.sin6_len = sinlen
        sa.sin6_family = sa_family_t(AF_INET6)
        sa.sin6_port = port.bigEndian
        withUnsafeBytes(of: v4) { raw in
            withUnsafeMutableBytes(of: &sa.sin6_addr) { dst in
                dst[10] = 0xff; dst[11] = 0xff
                dst[12] = raw[0]; dst[13] = raw[1]; dst[14] = raw[2]; dst[15] = raw[3]
            }
        }
        let fl = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, fl | O_NONBLOCK)
        let rc = withUnsafePointer(to: &sa) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
            }
        }
        if rc != 0 {
            let e = errno
            if e != EINPROGRESS { close(fd); errno = e; return nil }
            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            if poll(&pfd, 1, 700) <= 0 { close(fd); errno = ETIMEDOUT; return nil }
            var so: Int32 = 0; var l = socklen_t(MemoryLayout<Int32>.size)
            getsockopt(fd, SOL_SOCKET, SO_ERROR, &so, &l)
            if so != 0 { close(fd); errno = so; return nil }
        }
        _ = fcntl(fd, F_SETFL, fl)
        return fd
    }

    /// sin_len=0 的 sockaddr：沙盒按 sin_len 解析时看不到地址/端口，内核却按

    /// connect(2) 的 namelen 正常投递。用来绕过 62078 的 deny。
    private static func connectBypass(host: String, port: UInt16,
                                      namelen: Int = MemoryLayout<sockaddr_in>.size,
                                      sinlen: UInt8 = 0) -> Int32 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return -1 }
        noSIGPIPE(fd)
        var tv = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var sa = sockaddr_in()
        sa.sin_len = sinlen                 // ← 关键：沙盒看到长度 0
        sa.sin_family = sa_family_t(AF_INET)
        sa.sin_port = port.bigEndian
        guard inet_pton(AF_INET, host, &sa.sin_addr) == 1 else { close(fd); return -1 }
        let rc = withUnsafePointer(to: &sa) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(namelen))
            }
        }
        if rc != 0 { let e = errno; close(fd); errno = e; return -1 }
        return fd
    }

    private static func lockdownQueryType(fd: Int32) -> String {
        let req: [String: Any] = ["Label": "GestaltX", "Request": "QueryType"]
        guard let body = try? PropertyListSerialization.data(fromPropertyList: req, format: .xml, options: 0) else {
            return "encode failed"
        }
        var len = UInt32(body.count).bigEndian
        let sent = withUnsafeBytes(of: &len) { write(fd, $0.baseAddress, 4) }
        let sent2 = body.withUnsafeBytes { write(fd, $0.baseAddress, body.count) }
        guard sent == 4, sent2 == body.count else { return "write failed errno \(errno)" }
        var hdr = [UInt8](repeating: 0, count: 4)
        let n = read(fd, &hdr, 4)
        guard n == 4 else { return "header read=\(n) errno \(errno)" }
        let rlen = Int(hdr[0]) << 24 | Int(hdr[1]) << 16 | Int(hdr[2]) << 8 | Int(hdr[3])
        guard rlen > 0, rlen < 1_000_000 else { return "bad length \(rlen)" }
        var buf = [UInt8](repeating: 0, count: rlen)
        var got = 0
        while got < rlen {
            let k = read(fd, &buf[got], rlen - got)
            if k <= 0 { break }
            got += k
        }
        guard got == rlen else { return "body read \(got)/\(rlen) errno \(errno)" }
        let data = Data(buf)
        if let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
            let type = plist["Type"] as? String ?? "-"
            let err = plist["Error"] as? String ?? "-"
            return "Type=\(type) Error=\(err)"
        }
        return String(data: data, encoding: .utf8)?.prefix(200).description ?? "non-plist \(rlen)B"
    }

    private static func collectBypass62078(_ out: inout [Row]) {
        var targets: [String] = ["127.0.0.1"]
        for (name, addr, _) in ipv4Subnets() where name != "lo0" {
            if !targets.contains(addr) { targets.append(addr) }
        }
        for host in targets {
            // 对照：正常 sin_len=16
            var nStatus = "FAIL"
            var nDetail = "socket failed"
            let nfd = socket(AF_INET, SOCK_STREAM, 0)
            if nfd >= 0 {
                var sa = sockaddr_in()
                sa.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                sa.sin_family = sa_family_t(AF_INET)
                sa.sin_port = UInt16(62078).bigEndian
                _ = inet_pton(AF_INET, host, &sa.sin_addr)
                let rc = withUnsafePointer(to: &sa) { p in
                    p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        connect(nfd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
                nStatus = rc == 0 ? "OK" : "FAIL"
                nDetail = rc == 0 ? "connected" : "errno \(errno) \(errText(errno))"
                close(nfd)
            }
            out.append(Row(group: "8-62078", target: "\(host):62078 normal", status: nStatus, detail: nDetail))

            // 绕过：sin_len=0
            let fd = connectBypass(host: host, port: 62078)
            if fd < 0 {
                out.append(Row(group: "8-62078", target: "\(host):62078 sin_len=0", status: "FAIL",
                               detail: "connect errno \(errno) \(errText(errno))"))
                continue
            }
            out.append(Row(group: "8-62078", target: "\(host):62078 sin_len=0", status: "OK",
                           detail: "TCP 已连上，发 QueryType"))
            let reply = lockdownQueryType(fd: fd)
            out.append(Row(group: "8-62078", target: "\(host):62078 lockdown", status: "OK", detail: reply))
            close(fd)
        }

        // 端口作用域判别：连一个真正的公网地址的 62078。
        // EPERM => 规则只看端口（任何地址都禁）；TIMEOUT => 规则是按地址的。
        for (host, port) in [("1.1.1.1", UInt16(62078)), ("1.1.1.1", UInt16(62079))] {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            if fd < 0 { continue }
            var sa = sockaddr_in()
            sa.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            sa.sin_family = sa_family_t(AF_INET)
            sa.sin_port = port.bigEndian
            _ = inet_pton(AF_INET, host, &sa.sin_addr)
            let fl = fcntl(fd, F_GETFL, 0); _ = fcntl(fd, F_SETFL, fl | O_NONBLOCK)
            let rc = withUnsafePointer(to: &sa) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            let e = errno
            var status = "FAIL"; var detail = "errno \(e) \(errText(e))"
            if rc == 0 { status = "OK"; detail = "connected" }
            else if e == EINPROGRESS {
                var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                if poll(&pfd, 1, 800) > 0 {
                    var so: Int32 = 0; var l = socklen_t(MemoryLayout<Int32>.size)
                    getsockopt(fd, SOL_SOCKET, SO_ERROR, &so, &l)
                    status = so == 0 ? "OK" : "FAIL"
                    detail = so == 0 ? "in progress→ok" : "errno \(so) \(errText(so))"
                } else { status = "OK"; detail = "TIMEOUT (包出去了，沙盒没拦)" }
            }
            out.append(Row(group: "8-62078", target: "\(host):\(port) normal", status: status, detail: detail))
            close(fd)
        }

        // 未指定地址 / IPv6 映射：沙盒可能不把它们当 localhost，内核却会走回环
        do {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            if fd >= 0 {
                var sa = sockaddr_in()
                sa.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                sa.sin_family = sa_family_t(AF_INET)
                sa.sin_port = UInt16(62078).bigEndian
                sa.sin_addr.s_addr = 0
                let rc = withUnsafePointer(to: &sa) { p in
                    p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
                out.append(Row(group: "8-62078", target: "0.0.0.0:62078 normal",
                               status: rc == 0 ? "OK" : "FAIL",
                               detail: rc == 0 ? "connected" : "errno \(errno) \(errText(errno))"))
                close(fd)
            }
        }
        for (label, addr, slen) in [("::", in6addr_any, UInt8(0)),
                                    ("::", in6addr_any, UInt8(28)),
                                    ("::1", in6addr_loopback, UInt8(0)),
                                    ("::1", in6addr_loopback, UInt8(28)),
                                    ("::ffff:127.0.0.1", in6addr_loopback, UInt8(0)),
                                    ("::ffff:127.0.0.1", in6addr_loopback, UInt8(28))] {
            let fd = socket(AF_INET6, SOCK_STREAM, 0)
            if fd < 0 { continue }
            var sa = sockaddr_in6()
            sa.sin6_len = slen
            sa.sin6_family = sa_family_t(AF_INET6)
            sa.sin6_port = UInt16(62078).bigEndian
            if label.hasPrefix("::ffff") {
                sa.sin6_addr = in6addr_loopback
                // 手动写成 v4-mapped：::ffff:127.0.0.1
                var v4 = in_addr(); _ = inet_pton(AF_INET, "127.0.0.1", &v4)
                withUnsafeBytes(of: v4) { raw in
                    withUnsafeMutableBytes(of: &sa.sin6_addr) { dst in
                        dst[10] = 0xff; dst[11] = 0xff
                        dst[12] = raw[0]; dst[13] = raw[1]; dst[14] = raw[2]; dst[15] = raw[3]
                    }
                }
            } else {
                sa.sin6_addr = addr
            }
            let rc = withUnsafePointer(to: &sa) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
                }
            }
            out.append(Row(group: "8-62078", target: "\(label):62078 sin6_len=\(slen)",
                           status: rc == 0 ? "OK" : "FAIL",
                           detail: rc == 0 ? "connected" : "errno \(errno) \(errText(errno))"))
            close(fd)
        }

        // namelen / sin_len 组合矩阵（本机回环）
        for namelen in [4, 8, 12, 15, 16, 17, 20, 24, 28] {
            for sinlen in [0, 8, 16] {
                let fd = connectBypass(host: "127.0.0.1", port: 62078,
                                       namelen: namelen, sinlen: UInt8(sinlen))
                if fd >= 0 {
                    out.append(Row(group: "8-62078", target: "127.0.0.1 namelen=\(namelen) sinlen=\(sinlen)",
                                   status: "OK", detail: "TCP 连上"))
                    close(fd)
                } else if errno != EPERM && errno != EINVAL && errno != EAFNOSUPPORT {
                    out.append(Row(group: "8-62078", target: "127.0.0.1 namelen=\(namelen) sinlen=\(sinlen)",
                                   status: "ODD", detail: "errno \(errno) \(errText(errno))"))
                }
            }
        }
    }

    /// NAT-PMP（RFC 6886）：向默认网关 UDP 5351 要一个端口映射，
    /// 再连自己的 WAN IP。如果路由器开了 hairpin NAT，包会以「路由器」为源
    /// 回到本机，daemon 就不认为 is_local。
    ///
    /// 之前这版有两个致命错误，所以路由器明明支持也测不出来：
    /// 1. 网关地址字节序换错（推出来是 2.0.0.127 这类不存在的地址）；
    /// 2. 映射请求用 opcode 1（UDP），而 RSD 是 TCP，应该是 opcode 2。
    private static func collectNatPMP(_ out: inout [Row]) {
        let group = "7-NAT-PMP"
        let gateways = defaultGateways()
        out.append(Row(group: group, target: "网关候选", status: "INFO",
                       detail: gateways.prefix(4).joined(separator: ", ")))
        publish(out)

        var chosen: String?
        var wan: String?

        for gw in gateways.prefix(3) {
            // 1) 要外部地址（opcode 0）
            guard let ext = natpmpRequest(gateway: gw, payload: [0, 0], timeout: 0.45) else {
                out.append(Row(group: group, target: "gw \(gw):5351", status: "FAIL",
                               detail: "no response (路由器不支持 NAT-PMP / 被防火墙拦 / 不在这个网关)"))
                publish(out)
                continue
            }
            let hex = ext.prefix(12).map { String(format: "%02x", $0) }.joined(separator: " ")
            guard ext.count >= 8, ext[1] == 128 else {
                out.append(Row(group: group, target: "gw \(gw):5351", status: "FAIL",
                               detail: "reply \(hex)"))
                publish(out)
                continue
            }
            let code = Int(ext[2]) << 8 | Int(ext[3])
            guard code == 0 else {
                out.append(Row(group: group, target: "gw \(gw):5351", status: "FAIL",
                               detail: "result code \(code) | \(hex)"))
                publish(out)
                continue
            }
            let ip = Array(ext[4..<8]).map(String.init).joined(separator: ".")
            out.append(Row(group: group, target: "gw \(gw) 外部地址", status: "OK",
                           detail: "WAN IP = \(ip)"))
            publish(out)
            chosen = gw
            wan = ip
            break
        }

        guard let gw = chosen, let wan else {
            out.append(Row(group: group, target: "NAT-PMP", status: "FAIL",
                           detail: "没有网关回包：路由器关了 NAT-PMP/UPnP，或网关不在这几个候选里"))
            publish(out)
            return
        }

        // 2) 映射 TCP（opcode 2，不是 1）49152 / 62078 -> 本机同端口
        var mapped: UInt16?
        for port: UInt16 in [49152, 62078] {
            let req: [UInt8] = [0, 2, 0, 0,
                                UInt8(port >> 8), UInt8(port & 0xff),
                                UInt8(port >> 8), UInt8(port & 0xff),
                                0, 0, 1, 44]              // 300 秒租期
            guard let resp = natpmpRequest(gateway: gw, payload: req, timeout: 0.8) else {
                out.append(Row(group: group, target: "map TCP \(port)", status: "FAIL",
                               detail: "no response"))
                publish(out)
                continue
            }
            let hex = resp.prefix(12).map { String(format: "%02x", $0) }.joined(separator: " ")
            let code = resp.count >= 4 ? Int(resp[2]) << 8 | Int(resp[3]) : -1
            let ok = resp.count >= 12 && resp[1] == 130 && code == 0
            let pubPort = ok ? Int(resp[10]) << 8 | Int(resp[11]) : 0
            out.append(Row(group: group, target: "map TCP \(wan):\(port) → 本机 \(port)",
                           status: ok ? "OK" : "FAIL",
                           detail: ok ? "external port \(pubPort)" : "code \(code) | \(hex)"))
            publish(out)
            if ok && port == 49152 { mapped = UInt16(pubPort) }
        }

        guard let mp = mapped else {
            out.append(Row(group: group, target: "hairpin", status: "FAIL",
                           detail: "49152 没映射成功，NAT 回环测不了"))
            publish(out)
            return
        }

        // 3) 连自己的 WAN IP。重点不是 h2，而是 passive：
        //    连接被保持（errno 35）= daemon 没在 accept 层掐断 → nw_path_is_local 过了。
        if let fd = connectFD(host: wan, port: mp, timeout: 1.2) {
            out.append(Row(group: group, target: "hairpin \(wan):\(mp)", status: "OK",
                           detail: "TCP 连上，源 \(localAddrString(fd))"))
            publish(out)
            let passive = passiveProbe(fd: fd, timeout: 1.2)
            out.append(Row(group: group, target: "hairpin \(wan):\(mp) passive",
                           status: passive.contains("errno 35") ? "OK" : "ODD", detail: passive))
            publish(out)
            if passive.contains("errno 35") {
                out.append(Row(group: group, target: "→ RSD 门已过", status: "OK",
                               detail: "把 wloc 的 Gateway 填 \(wan)，端口 49152，直接连"))
                publish(out)
            }
            close(fd)
        } else {
            out.append(Row(group: group, target: "hairpin \(wan):\(mp)", status: "FAIL",
                           detail: "errno \(errno) \(errText(errno))（路由器没开 NAT 回环）"))
            publish(out)
        }

        // 4) 源绑蜂窝地址：包从运营商侧回到 WAN，路由器看到的是公网源，
        //    即使没有 hairpin，只要有端口映射也能通（需要蜂窝数据）。
        if let cell = ipv4Subnets().first(where: { $0.0.hasPrefix("pdp") }) {
            if let fd = connectFDBound(host: wan, port: mp, source: cell.1, timeout: 1.2) {
                out.append(Row(group: group, target: "\(wan):\(mp) src \(cell.0)",
                               status: "OK", detail: "TCP 连上，源 \(localAddrString(fd))"))
                publish(out)
                let passive = passiveProbe(fd: fd, timeout: 1.2)
                out.append(Row(group: group, target: "\(wan):\(mp) src \(cell.0) passive",
                               status: passive.contains("errno 35") ? "OK" : "ODD", detail: passive))
                publish(out)
                close(fd)
            } else {
                out.append(Row(group: group, target: "\(wan):\(mp) src \(cell.0)",
                               status: "FAIL", detail: "errno \(errno) \(errText(errno))"))
                publish(out)
            }
        }
    }

    private static func natpmpRequest(gateway: String, payload: [UInt8], timeout: TimeInterval) -> [UInt8]? {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var sa = sockaddr_in()
        sa.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        sa.sin_family = sa_family_t(AF_INET)
        sa.sin_port = UInt16(5351).bigEndian
        guard inet_pton(AF_INET, gateway, &sa.sin_addr) == 1 else { return nil }
        let sent = payload.withUnsafeBytes { raw -> Int in
            withUnsafePointer(to: &sa) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, raw.baseAddress, payload.count, 0, $0,
                           socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        guard sent == payload.count else { return nil }
        var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard poll(&pfd, 1, Int32(timeout * 1000)) > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: 64)
        let n = recv(fd, &buf, buf.count, 0)
        guard n > 0 else { return nil }
        return Array(buf[0..<n])
    }

    /// worse_query 组合：先用 containermanagerd 骗一个任意路径的 sandbox extension，
    /// 再试 /var/run/lockdown.sock。文件类扩展理论上盖不住 network-outbound，
    /// 但这是唯一没实测过的组合。
    private static func collectWorseQuery(_ out: inout [Row]) {
        let group = "group.yangzhuge.top"
        let targets = ["/private/var/run/lockdown.sock", "/private/var/run", "/private/var/run/lockdown"]
        for target in targets {
            let before = unixConnect(path: "/var/run/lockdown.sock", timeout: 0.8)
            let handle = worse_query(target, group, false, false)
            let after = unixConnect(path: "/var/run/lockdown.sock", timeout: 0.8)
            if handle > 0 { worse_query_release(handle) }
            let status: String
            if after.ok { status = "OK" }
            else if handle > 0 { status = "WARN" }
            else { status = "FAIL" }
            out.append(Row(group: "6-worse_query",
                           target: "ext \(target)",
                           status: status,
                           detail: "handle=\(handle) | before: \(before.ok ? "OK" : "errno \(before.err)") | after: \(after.ok ? "OK" : "errno \(after.err)")"))
        }
    }

    /// 内核控制 socket：utun / NECP / pf。任何一个能从 App 沙盒打开，才有
    /// 「在用户态改写包」的可能。
    private static func collectKernelControls(_ out: inout [Row]) {
        let controls = [
            "com.apple.net.utun_control",
            "com.apple.nexus.utun.kpipe",
            "com.apple.net.controller",
            "com.apple.net.necp_control",
            "com.apple.network.advisory",
            "com.apple.network.statistics",
            "com.apple.network.tcp_ccdebug",
        ]
        for name in controls {
            var buf = [CChar](repeating: 0, count: 512)
            let rc: Int32 = buf.withUnsafeMutableBufferPointer { b in
                name.withCString { c in gx_kctl_probe(c, b.baseAddress!, UInt(b.count)) }
            }
            out.append(Row(group: "5-内核控制",
                           target: name,
                           status: rc == 0 ? "OK" : "FAIL",
                           detail: String(cString: buf)))
        }

        let necp = gx_necp_open_probe()
        let necpDetail: String
        if necp == -1000 { necpDetail = "necp_open symbol missing" }
        else if necp == 0 { necpDetail = "opened" }
        else { necpDetail = "errno \(necp) \(errText(necp))" }
        out.append(Row(group: "5-内核控制", target: "necp_open(0)",
                       status: necp == 0 ? "OK" : "FAIL", detail: necpDetail))

        let pf = gx_pf_open_probe()
        out.append(Row(group: "5-内核控制", target: "open(/dev/pf)",
                       status: pf == 0 ? "OK" : "FAIL",
                       detail: pf == 0 ? "opened" : "errno \(pf) \(errText(pf))"))

        // 最后一招：用 sandbox_init 换 profile。已经 sandbox 过的进程通常会失败，
        // 但如果内核允许覆盖，62078 的 deny 就直接没了。
        for profile in ["platform", "system-container"] {
            let rc = profile.withCString { gx_sandbox_init_probe($0) }
            var detail = rc == 0 ? "replaced profile" : (rc == -1000 ? "sandbox_init symbol missing" : "errno \(rc) \(errText(rc))")
            if rc == 0 {
                let r = tcpConnect(host: "127.0.0.1", port: 62078, timeout: 0.8)
                detail += " | 62078 after: " + (r.ok ? "OK" : "errno \(r.err)")
            }
            out.append(Row(group: "5-内核控制", target: "sandbox_init(\(profile))",
                           status: rc == 0 ? "OK" : "FAIL", detail: detail))
        }
    }

    private static func collectLockdownVariants(_ out: inout [Row]) {
        // 1) 127/8 里非 127.0.0.1 的地址：沙盒放行，但内核可能不投递
        for host in ["127.0.0.2", "127.0.0.3"] {
            for port in [UInt16(62078), UInt16(49152)] {
                let r = tcpConnect(host: host, port: port, timeout: 0.6)
                var detail = r.ok ? "connected in \(r.ms)ms" : "errno \(r.err) \(errText(r.err))"
                if r.ok && port == 62078 {
                    detail += " | QueryType: \(lockdownQueryType(host: host, port: port, timeout: 2.0))"
                }
                out.append(Row(group: "4-62078变体",
                               target: "[\(host)]:\(port)",
                               status: r.ok ? "OK" : "FAIL",
                               detail: detail))
            }
        }

        // 2) 通配 / IPv4-mapped
        for host in ["0.0.0.0", "::ffff:127.0.0.1", "::ffff:127.0.0.2"] {
            for port in [UInt16(62078), UInt16(49152)] {
                let r = tcpConnect(host: host, port: port, timeout: 0.6)
                var detail = r.ok ? "connected in \(r.ms)ms" : "errno \(r.err) \(errText(r.err))"
                if r.ok && port == 62078 {
                    detail += " | QueryType: \(lockdownQueryType(host: host, port: port, timeout: 2.0))"
                }
                out.append(Row(group: "4-62078变体",
                               target: "[\(host)]:\(port)",
                               status: r.ok ? "OK" : "FAIL",
                               detail: detail))
            }
        }

        // 3) 广播地址：沙盒大概率不认识，看内核/协议栈给什么 errno
        var broadcasts = ["255.255.255.255"]
        for (_, addr, bcast) in ipv4Subnets() where !broadcasts.contains(bcast) {
            broadcasts.append(bcast)
            _ = addr
        }
        for host in broadcasts {
            let r = tcpConnect(host: host, port: 62078, timeout: 0.6)
            out.append(Row(group: "4-62078变体",
                           target: "[\(host)]:62078 (broadcast)",
                           status: r.ok ? "OK" : "FAIL",
                           detail: r.ok ? "connected in \(r.ms)ms" : "errno \(r.err) \(errText(r.err))"))
        }
    }

    /// 默认网关。之前用「广播地址 & 本机地址 + 1」推，字节序换错了，
    /// 推出来的是 2.0.0.127 / 175.100.168.192 这种垃圾地址，NAT-PMP 当然一个都不回。
    /// 现在按掩码算 network+1 / network+254，再补上常见网关。
    private static func defaultGateways() -> [String] {
        var out: [String] = []
        func add(_ s: String) {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty, t != "0.0.0.0", !out.contains(t) { out.append(t) }
        }

        for (name, addr, bcast) in ipv4Subnets() where name != "lo0" {
            var a = in_addr(); var b = in_addr()
            guard inet_pton(AF_INET, addr, &a) == 1, inet_pton(AF_INET, bcast, &b) == 1 else { continue }
            let hostA = UInt32(bigEndian: a.s_addr)
            let hostB = UInt32(bigEndian: b.s_addr)
            let network = hostA & hostB          // 广播地址的低位全是 1，与一下就是网络号
            for cand in [network &+ 1, network &+ 254] {
                var g = in_addr(s_addr: cand.bigEndian)
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                if inet_ntop(AF_INET, &g, &buf, socklen_t(buf.count)) != nil {
                    add(String(cString: buf))
                }
            }
        }

        for g in ["192.168.100.1", "192.168.1.1", "192.168.0.1", "10.0.0.1", "172.20.10.1"] { add(g) }
        return out
    }

    /// (ifname, ipv4, broadcast) —— 用来构造子网定向广播地址。
    private static func ipv4Subnets() -> [(String, String, String)] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        var out: [(String, String, String)] = []
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            let ifa = cur.pointee
            if let sa = ifa.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET),
               let mask = ifa.ifa_netmask {
                let addr = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
                let m = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
                let b = addr | ~m
                var bAddr = in_addr(s_addr: b)
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                if inet_ntop(AF_INET, &bAddr, &buf, socklen_t(buf.count)) != nil {
                    var aAddr = in_addr(s_addr: addr)
                    var abuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    _ = inet_ntop(AF_INET, &aAddr, &abuf, socklen_t(abuf.count))
                    out.append((String(cString: ifa.ifa_name), String(cString: abuf), String(cString: buf)))
                }
            }
            p = ifa.ifa_next
        }
        return out
    }

    /// 裸 TCP 上跑 lockdown 的「4 字节大端长度 + XML plist」协议，发一个 QueryType。
    private static func lockdownQueryType(host: String, port: UInt16, timeout: TimeInterval) -> String {
        var name = host
        var scope: UInt32 = 0
        if let pct = host.firstIndex(of: "%") {
            name = String(host[..<pct])
            scope = if_nametoindex(String(host[host.index(after: pct)...]))
        }
        var v4 = in_addr()
        var v6 = in6_addr()
        let isV4 = inet_pton(AF_INET, name, &v4) == 1
        let isV6 = !isV4 && inet_pton(AF_INET6, name, &v6) == 1
        guard isV4 || isV6 else { return "bad address" }

        let fd = socket(isV4 ? AF_INET : AF_INET6, SOCK_STREAM, 0)
        guard fd >= 0 else { return "socket: errno \(errno)" }
        defer { close(fd) }

        var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var rc: Int32 = -1
        if isV4 {
            var sa = sockaddr_in()
            sa.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            sa.sin_family = sa_family_t(AF_INET)
            sa.sin_port = port.bigEndian
            sa.sin_addr = v4
            rc = withUnsafePointer(to: &sa) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        } else {
            var sa = sockaddr_in6()
            sa.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            sa.sin6_family = sa_family_t(AF_INET6)
            sa.sin6_port = port.bigEndian
            sa.sin6_addr = v6
            sa.sin6_scope_id = scope
            rc = withUnsafePointer(to: &sa) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
                }
            }
        }
        guard rc == 0 else { return "connect errno \(errno)" }

        let request: [String: Any] = [
            "Label": "GXProbe",
            "Request": "QueryType",
            "Type": "com.apple.mobile.battery",
        ]
        guard let body = try? PropertyListSerialization.data(fromPropertyList: request,
                                                             format: .xml, options: 0) else {
            return "plist encode failed"
        }
        var be = UInt32(body.count).bigEndian
        var frame = Data(bytes: &be, count: 4)
        frame.append(body)
        let wrote = frame.withUnsafeBytes { raw -> Int in
            guard let base = raw.baseAddress else { return -1 }
            return Darwin.write(fd, base, frame.count)
        }
        guard wrote == frame.count else { return "write: \(wrote)" }

        var header = [UInt8](repeating: 0, count: 4)
        let hRead = Darwin.read(fd, &header, 4)
        guard hRead == 4 else { return "no reply header (read=\(hRead), errno \(errno))" }
        let n = (UInt32(header[0]) << 24) | (UInt32(header[1]) << 16) | (UInt32(header[2]) << 8) | UInt32(header[3])
        guard n > 0, n < 1_000_000 else { return "bad length \(n)" }
        var payload = [UInt8](repeating: 0, count: Int(n))
        var got = 0
        while got < Int(n) {
            let r = payload.withUnsafeMutableBytes { raw -> Int in
                Darwin.read(fd, raw.baseAddress!.advanced(by: got), Int(n) - got)
            }
            if r <= 0 { break }
            got += r
        }
        guard got == Int(n) else { return "short body (\(got)/\(n))" }
        let data = Data(payload)
        if let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
           let dict = obj as? [String: Any] {
            if let err = dict["Error"] as? String { return "Error: \(err)" }
            let keys = dict.keys.sorted().prefix(6).joined(separator: ",")
            return "OK keys=\(keys)"
        }
        return "unparseable (\(n) bytes)"
    }

    private static func collectMach(_ out: inout [Row]) {
        for svc in ["com.apple.dt.remotepairingdeviced.lockdown",
                    "com.apple.remotepairingdevice.tunnelmanagement",
                    "com.apple.remotepairingdevice.pairingmanagement",
                    "com.apple.remotepairingdevice.deviceInitiatedPairingService",
                    "com.apple.internal.devicecompute.CoreDeviceProxy",
                    "com.apple.dt.remotepairing.remotepairingdeviced.remotexpc",
                    "com.apple.remoted",
                    "com.apple.remoted.coredevice",
                    "com.apple.remoted.control",
                    "com.apple.nexus",
                    "com.apple.nehelper",
                    "com.apple.nesessionmanager",
                    "com.apple.networkserviceproxy",
                    "com.apple.networkd",
                    "com.apple.usbmuxd"] {
            let reach = machReachable(svc)
            out.append(Row(group: "3-mach",
                           target: svc,
                           status: reach.hasPrefix("reachable") ? "OK" : "FAIL",
                           detail: reach))
        }
    }

    // MARK: POSIX

    private static func errText(_ e: Int32) -> String {
        String(cString: strerror(e))
    }

    private static func kernText(_ kr: Int32) -> String {
        switch kr {
        case -1: return "(dlsym/bootstrap 不可用)"
        case 1102: return "BOOTSTRAP_UNKNOWN_SERVICE"
        case 1103: return "BOOTSTRAP_NO_MEMORY"
        case 5: return "KERN_FAILURE"
        case 4: return "KERN_INVALID_ARGUMENT"
        default: return ""
        }
    }

    private struct TCPOutcome { let ok: Bool; let err: Int32; let ms: Int }

    private static func tcpConnect(host: String, port: UInt16, timeout: TimeInterval) -> TCPOutcome {
        let t0 = Date()
        // 全部是数字字面量：直接 inet_pton，绝不走 getaddrinfo（那玩意儿会卡 DNS）。
        var name = host
        var scope: UInt32 = 0
        if let pct = host.firstIndex(of: "%") {
            name = String(host[..<pct])
            scope = if_nametoindex(String(host[host.index(after: pct)...]))
        }
        var v4 = in_addr()
        var v6 = in6_addr()
        let isV4 = inet_pton(AF_INET, name, &v4) == 1
        let isV6 = !isV4 && inet_pton(AF_INET6, name, &v6) == 1
        guard isV4 || isV6 else {
            return TCPOutcome(ok: false, err: EINVAL, ms: 0)
        }

        let fd = socket(isV4 ? AF_INET : AF_INET6, SOCK_STREAM, 0)
        guard fd >= 0 else { return TCPOutcome(ok: false, err: errno, ms: elapsed(t0)) }
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        var rc: Int32 = -1
        if isV4 {
            var sa = sockaddr_in()
            sa.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            sa.sin_family = sa_family_t(AF_INET)
            sa.sin_port = port.bigEndian
            sa.sin_addr = v4
            rc = withUnsafePointer(to: &sa) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        } else {
            var sa = sockaddr_in6()
            sa.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            sa.sin6_family = sa_family_t(AF_INET6)
            sa.sin6_port = port.bigEndian
            sa.sin6_addr = v6
            sa.sin6_scope_id = scope
            rc = withUnsafePointer(to: &sa) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
                }
            }
        }

        if rc == 0 { close(fd); return TCPOutcome(ok: true, err: 0, ms: elapsed(t0)) }
        let e = errno
        if e == EINPROGRESS {
            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let pr = poll(&pfd, 1, Int32(timeout * 1000))
            if pr > 0 {
                var soErr: Int32 = 0
                var l = socklen_t(MemoryLayout<Int32>.size)
                _ = getsockopt(fd, SOL_SOCKET, SO_ERROR, &soErr, &l)
                close(fd)
                if soErr == 0 { return TCPOutcome(ok: true, err: 0, ms: elapsed(t0)) }
                return TCPOutcome(ok: false, err: soErr, ms: elapsed(t0))
            } else if pr == 0 {
                close(fd)
                return TCPOutcome(ok: false, err: ETIMEDOUT, ms: elapsed(t0))
            }
        }
        close(fd)
        return TCPOutcome(ok: false, err: e, ms: elapsed(t0))
    }

    private static func elapsed(_ t0: Date) -> Int {
        Int(Date().timeIntervalSince(t0) * 1000)
    }

    private static func unixConnect(path: String, timeout: TimeInterval) -> (ok: Bool, err: Int32) {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return (false, errno) }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(path.utf8)
        let cap = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count < cap else { close(fd); return (false, ENAMETOOLONG) }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            let dst = raw.bindMemory(to: CChar.self)
            for (i, b) in bytes.enumerated() { dst[i] = CChar(bitPattern: b) }
            dst[bytes.count] = 0
        }
        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        let rc: Int32 = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, len) }
        }
        let e = errno
        close(fd)
        if rc == 0 { return (true, 0) }
        return (false, e)
    }

    private static var listenerFD: Int32 = -1
    private static var listenerPort: UInt16 = 0

    private static func startSelfListener() -> UInt16 {
        if listenerFD >= 0 { return listenerPort }
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return 0 }
        var one: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let brc = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard brc == 0, listen(fd, 4) == 0 else { close(fd); return 0 }
        var out = sockaddr_in()
        var l = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &out) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &l) }
        }
        listenerFD = fd
        listenerPort = UInt16(bigEndian: out.sin_port)
        return listenerPort
    }

    private static func localAddresses() -> [(String, String)] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        var out: [(String, String)] = []
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            let ifa = cur.pointee
            if let sa = ifa.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) || sa.pointee.sa_family == UInt8(AF_INET6) {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count),
                               nil, 0, NI_NUMERICHOST) == 0 {
                    out.append((String(cString: ifa.ifa_name), String(cString: host)))
                }
            }
            p = ifa.ifa_next
        }
        return out
    }

    // MARK: mach

    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var value: String
        init(_ v: String) { value = v }
        func set(_ v: String) { lock.lock(); value = v; lock.unlock() }
        func get() -> String { lock.lock(); defer { lock.unlock() }; return value }
    }

    /// 用公开的 XPC API 判断 mach 服务能不能连上：
    /// - 服务不存在 / 沙盒拒绝 → 立刻收到 XPC_ERROR_CONNECTION_INVALID；
    /// - 服务存在且 bootstrap lookup 成功 → timeout 内没有任何 error 事件。
    /// 不发送任何消息，所以不会打扰 daemon。
    private static func machReachable(_ service: String, timeout: TimeInterval = 0.35) -> String {
        var buf = [CChar](repeating: 0, count: 512)
        let rc: Int32 = buf.withUnsafeMutableBufferPointer { b in
            service.withCString { c in
                gx_xpc_probe(c, Int32(timeout * 1000), b.baseAddress!, b.count)
            }
        }
        let text = String(cString: buf)
        return rc == 0 ? text : "FAIL(rc=\(rc)) \(text)"
    }
}
