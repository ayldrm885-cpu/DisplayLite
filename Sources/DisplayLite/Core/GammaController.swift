import Foundation
import CoreGraphics

/// Smooth hardware Gamma LUT brightness dimming for external displays (preserves original ICC profile LUT).
final class GammaController {
    static let shared = GammaController()

    private struct SavedLUT {
        let count: UInt32
        let red: [CGGammaValue]
        let green: [CGGammaValue]
        let blue: [CGGammaValue]
    }

    private var originalLUTs: [CGDirectDisplayID: SavedLUT] = [:]
    private var currentLevels: [CGDirectDisplayID: Double] = [:]

    private init() {}

    func currentLevel(for displayID: CGDirectDisplayID) -> Double {
        currentLevels[displayID] ?? 1.0
    }

    func setBrightness(_ level: Double, for displayID: CGDirectDisplayID) {
        let clamped = Swift.max(0.08, Swift.min(1.0, level))
        captureOriginalIfNeeded(for: displayID)

        if clamped >= 0.995 {
            restoreOriginal(for: displayID)
            currentLevels[displayID] = 1.0
            return
        }

        if let orig = originalLUTs[displayID] {
            let scale = Float(clamped)
            var r = orig.red.map { $0 * scale }
            var g = orig.green.map { $0 * scale }
            var b = orig.blue.map { $0 * scale }
            CGSetDisplayTransferByTable(displayID, orig.count, &r, &g, &b)
        } else {
            CGSetDisplayTransferByFormula(
                displayID,
                0, Float(clamped), 1.0,
                0, Float(clamped), 1.0,
                0, Float(clamped), 1.0
            )
        }
        currentLevels[displayID] = clamped
    }

    func restoreOriginal(for displayID: CGDirectDisplayID) {
        if let orig = originalLUTs[displayID] {
            var r = orig.red
            var g = orig.green
            var b = orig.blue
            CGSetDisplayTransferByTable(displayID, orig.count, &r, &g, &b)
        }
        currentLevels[displayID] = 1.0
    }

    func restoreAll() {
        for displayID in originalLUTs.keys {
            restoreOriginal(for: displayID)
        }
        originalLUTs.removeAll()
        currentLevels.removeAll()
        CGDisplayRestoreColorSyncSettings()
    }

    func clearCache(for displayID: CGDirectDisplayID) {
        originalLUTs.removeValue(forKey: displayID)
    }

    private func captureOriginalIfNeeded(for displayID: CGDirectDisplayID) {
        guard originalLUTs[displayID] == nil else { return }
        let capacity = CGDisplayGammaTableCapacity(displayID)
        guard capacity > 0 else { return }
        var red = [CGGammaValue](repeating: 0, count: Int(capacity))
        var green = [CGGammaValue](repeating: 0, count: Int(capacity))
        var blue = [CGGammaValue](repeating: 0, count: Int(capacity))
        var sampleCount: UInt32 = 0
        let err = CGGetDisplayTransferByTable(displayID, capacity, &red, &green, &blue, &sampleCount)
        if err == .success && sampleCount > 0 {
            originalLUTs[displayID] = SavedLUT(
                count: sampleCount,
                red: Array(red.prefix(Int(sampleCount))),
                green: Array(green.prefix(Int(sampleCount))),
                blue: Array(blue.prefix(Int(sampleCount)))
            )
        }
    }
}
