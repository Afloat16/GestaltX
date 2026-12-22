// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 huamidev
import SwiftUI

/// 免 VPN 回环验证：走 lockdownd 的 AF_UNIX socket（/var/run/lockdown.sock），
/// 绕开 App 沙盒对 TCP 62078 的 deny。三步分别验证「能连上 / 能配对 / 能拿隧道」。
struct UnixLoopbackDiagView: View {
    @State private var log = """
    点上面的按钮开始。

    ① 只读：connect /var/run/lockdown.sock → QueryType → GetValue → StartService(CoreDeviceProxy)
    ② 配对：设备本地生成经典 PairingFile（会弹「信任此电脑？」，需解锁）
    ③ 隧道：StartSession → CoreDeviceProxy → CDTunnel 握手
    """
    @State private var running = false

    var body: some View {
        List {
            Section {
                actionRow("① unix socket 探测", systemImage: "1.circle") {
                    Self.callDiag()
                }
                actionRow("② 设备本地配对", systemImage: "2.circle") {
                    Self.callPair()
                }
                actionRow("③ 打开 CoreDeviceProxy 隧道", systemImage: "3.circle") {
                    Self.callCoreDevice()
                }
            } footer: {
                Text("全部在本机完成：不经过 TCP 62078、不需要 LocalDevVPN、不需要电脑。配对文件写在 App 容器的 Documents/unix_pairing.plist。")
                    .font(.caption2)
            }

            Section {
                NavigationLink {
                    ExtendedProbeView()
                } label: {
                    Label("扩展探测（TCP 矩阵 / 更多路径 / mach 服务）", systemImage: "tablecells")
                }
            } footer: {
                Text("① 被 EPERM 之后跑这个：先开个人热点，再看 172.20.10.1 与各本机地址的差别。")
                    .font(.caption2)
            }

            Section("日志") {
                Text(log)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ShareLink(item: log) {
                    Label("导出日志", systemImage: "square.and.arrow.up")
                }
            }
        }
        .navigationTitle("免 VPN 回环验证")
    }

    @ViewBuilder
    private func actionRow(_ title: String, systemImage: String, _ work: @escaping () -> String) -> some View {
        Button {
            guard !running else { return }
            running = true
            log += "\n\n===== \(title) =====\n"
            DispatchQueue.global(qos: .userInitiated).async {
                let result = work()
                DispatchQueue.main.async {
                    log += result + "\n"
                    running = false
                }
            }
        } label: {
            HStack {
                Label(title, systemImage: systemImage)
                Spacer()
                if running { ProgressView() }
            }
        }
        .disabled(running)
    }

    // MARK: - C 调用（阻塞，已在后台线程）

    static func defaultPairingPath() -> String {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("unix_pairing.plist").path
    }

    static func callDiag() -> String {
        #if GXDEVICECONSOLE
        guard let p = gx_unix_diag() else { return "gx_unix_diag returned NULL" }
        defer { gx_string_free(p) }
        return String(cString: p)
        #else
        return "本构建没有编译 GXDeviceConsole 原生库。"
        #endif
    }

    static func callPair() -> String {
        #if GXDEVICECONSOLE
        let path = defaultPairingPath()
        guard let p = path.withCString({ gx_unix_pair("GestaltX", $0) }) else {
            return "gx_unix_pair returned NULL"
        }
        defer { gx_string_free(p) }
        return String(cString: p)
        #else
        return "本构建没有编译 GXDeviceConsole 原生库。"
        #endif
    }

    static func callCoreDevice() -> String {
        #if GXDEVICECONSOLE
        let path = defaultPairingPath()
        guard FileManager.default.fileExists(atPath: path) else {
            return "还没有配对文件：先跑 ② 设备本地配对。\n期望路径：\(path)"
        }
        guard let p = path.withCString({ gx_unix_coredevice($0) }) else {
            return "gx_unix_coredevice returned NULL"
        }
        defer { gx_string_free(p) }
        return String(cString: p)
        #else
        return "本构建没有编译 GXDeviceConsole 原生库。"
        #endif
    }
}
