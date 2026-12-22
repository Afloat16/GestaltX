// SPDX-License-Identifier: GPL-3.0-only
import Foundation

enum VersionSupport {
    // Supported OS versions; individual capabilities still depend on device access.
    static let range = "iOS 26.0 – 27.4 Beta"

    static func contains(_ version: OperatingSystemVersion) -> Bool {
        if version.majorVersion == 26 { return true }
        if version.majorVersion == 27 { return version.minorVersion <= 4 }
        return false
    }
    static var current: Bool { contains(ProcessInfo.processInfo.operatingSystemVersion) }
    static var label: String { L(current ? "Supported" : "Unsupported") }
}
