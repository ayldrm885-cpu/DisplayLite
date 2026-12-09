import Foundation
import IOKit
import CoreGraphics

/// Lightweight logger and IORegistry hardware display probe (detects real connected external monitors & live hardware nits).
enum HardwareDisplayProbe {

    private static let logURL: URL = {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/DisplayLite.log")
    }()

    static func log(_ message: String) {
        let df = ISO8601DateFormatter()
        let line = "[\(df.string(from: Date()))] \(message)\n"
        if let data = line.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: logURL.path) {
                if let handle = try? FileHandle(forWritingTo: logURL) {
                    handle.seekToEndOfFile()
                    handle.write(data)
                    try? handle.close()
                }
            } else {
                try? data.write(to: logURL)
            }
        }
    }

    /// Queries AppleCLCD2 in IORegistry to count genuinely connected physical external monitors (ignoring macOS headless virtual displays!).
    static func connectedExternalHardwareNames() -> [String] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleCLCD2"), &iterator) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }

        var names: [String] = []
        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { break }
            defer { IOObjectRelease(service) }

            if let attrs = IORegistryEntryCreateCFProperty(service, "DisplayAttributes" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
               let productAttrs = attrs["ProductAttributes"] as? [String: Any],
               let productName = productAttrs["ProductName"] as? String,
               !productName.isEmpty {
                names.append(productName)
            }
        }
        return names
    }

    /// Reads real-time hardware nits and max nits cap for the built-in Apple Silicon display from AppleCLCD2.
    /// Filters strictly by `BLNitsCap` so external/unused display pipes (which report 65536 = 1 nit) are skipped.
    static func readBuiltinHardwareNits() -> (currentNits: Int, maxNits: Int)? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleCLCD2"), &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { break }
            defer { IOObjectRelease(service) }

            // Only the built-in panel's AppleCLCD2 exposes BLNitsCap
            guard let capVal = IORegistryEntryCreateCFProperty(service, "BLNitsCap" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber else {
                continue
            }
            let maxN = Int((capVal.doubleValue / 65536.0).rounded())
            guard maxN >= 200 && maxN <= 2000 else { continue }

            if let levelVal = IORegistryEntryCreateCFProperty(service, "IOMFBBrightnessLevel" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber {
                let level = levelVal.doubleValue
                if level >= 0 && level < 1_000_000_000 {
                    let current = Int((level / 65536.0).rounded())
                    return (max(0, current), maxN)
                }
            }
            return (0, maxN)
        }
        return nil
    }

    /// Default max SDR nits estimate for displays (overridable in Settings for external monitors).
    static func defaultMaxNits(for displayName: String, isBuiltin: Bool) -> Int {
        if isBuiltin {
            return 500
        }
        let upper = displayName.uppercased()
        if upper.contains("STUDIO DISPLAY") { return 600 }
        if upper.contains("PRO DISPLAY") { return 1000 }
        return 350
    }

    static func computeNits(brightness: Double, isBuiltin: Bool, maxNits: Int) -> Int {
        if isBuiltin {
            // If XDR boost / high EDR headroom is active (> 515 nits), show actual live hardware nits from AppleCLCD2
            if let hw = readBuiltinHardwareNits(), hw.currentNits > 515 && brightness > 0.95 {
                return hw.currentNits
            }
            // Instantaneous linear brightness via DisplayServices (updates synchronously on F1/F2 without IOReg lag)
            var lin: Float = 0
            if PrivateAPIs.getLinearBrightness?(1, &lin) == 0 {
                return max(0, Int((Double(lin) * Double(maxNits)).rounded()))
            }
            return max(0, Int((pow(max(0, min(1, brightness)), 2.0) * Double(maxNits)).rounded()))
        }
        return max(0, Int((max(0, min(1, brightness)) * Double(maxNits)).rounded()))
    }
}
