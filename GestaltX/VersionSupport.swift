// SPDX-License-Identifier: GPL-3.0-only
import Foundation

enum VersionSupport {
    // Supported OS versions; individual capabilities still depend on device access.
    static let range = "iOS 26.x – 27.x"

    static func contains(_ version: OperatingSystemVersion) -> Bool {
        version.majorVersion == 26 || version.majorVersion == 27
    }
    static var current: Bool { contains(ProcessInfo.processInfo.operatingSystemVersion) }
    static var label: String { L(current ? "Supported" : "Unsupported") }
}
