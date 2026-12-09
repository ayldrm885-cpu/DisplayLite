import Foundation

/// Manages Launch-at-Login via a clean per-user LaunchAgent plist (works reliably for local .app bundles).
enum LaunchAtLogin {
    private static let label = "com.displaylite.app"

    private static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    static func setEnabled(_ enabled: Bool) {
        let fm = FileManager.default
        if enabled {
            let launchAgentsDir = plistURL.deletingLastPathComponent()
            try? fm.createDirectory(at: launchAgentsDir, withIntermediateDirectories: true)

            let bundlePath = Bundle.main.bundlePath
            let programArgs: [String] = bundlePath.hasSuffix(".app")
                ? ["/usr/bin/open", "-a", bundlePath]
                : [ProcessInfo.processInfo.arguments[0]]

            let plist: [String: Any] = [
                "Label": label,
                "ProgramArguments": programArgs,
                "RunAtLoad": true,
                "KeepAlive": false
            ]

            if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                try? data.write(to: plistURL, options: .atomic)
            }
        } else {
            try? fm.removeItem(at: plistURL)
        }
    }
}
