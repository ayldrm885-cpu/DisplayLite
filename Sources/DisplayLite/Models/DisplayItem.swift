import Foundation
import CoreGraphics

struct DisplayResolutionOption: Identifiable, Hashable {
    let id: String
    let width: Int
    let height: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let isHiDPI: Bool
    let maxRefreshRate: Double
    let isNotchMode: Bool

    var label: String {
        "\(width) × \(height)"
    }

    var detailLabel: String {
        isHiDPI ? "\(width) × \(height) (HiDPI)" : "\(width) × \(height)"
    }
}

struct DisplayModeRecord {
    let cgMode: CGDisplayMode
    let width: Int
    let height: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let refreshRate: Double
    let isHiDPI: Bool

    var resolutionKey: String {
        "\(width)x\(height)_\(isHiDPI ? "hi" : "lo")"
    }
}

enum BrightnessBackend: String, Codable, CaseIterable {
    case native      // Built-in Apple display (DisplayServices)
    case ddc         // External monitor hardware DDC/CI
    case gamma       // Software / Hardware Gamma LUT dimming
    case combined    // DDC + Gamma below minimum
}

struct DisplayItem: Identifiable, Equatable {
    let id: CGDirectDisplayID
    var name: String
    var isBuiltin: Bool
    var isEnabled: Bool
    var isMain: Bool
    var isMirrored: Bool
    var mirrorMasterID: CGDirectDisplayID?

    // Resolution & Refresh
    var currentWidth: Int
    var currentHeight: Int
    var currentPixelWidth: Int
    var currentPixelHeight: Int
    var currentRefreshRate: Double
    var isHiDPI: Bool
    var rotation: Int // 0, 90, 180, 270
    var canRotate: Bool

    // Notch (Built-in MacBook with notch)
    var supportsNotchToggle: Bool
    var isNotchEnabled: Bool

    // Brightness
    var brightness: Double // 0.0 ... 1.0
    var currentNits: Int
    var maxNits: Int
    var brightnessBackend: BrightnessBackend
    var supportsDDC: Bool
    var ddcVolume: Double?
    var ddcContrast: Double?
    var supportsAutoBrightness: Bool
    var autoBrightnessEnabled: Bool

    // Available options
    var resolutionOptions: [DisplayResolutionOption]
    var refreshRateOptions: [Double]

    var resolutionText: String {
        "\(currentWidth)×\(currentHeight)"
    }

    var refreshRateText: String {
        if currentRefreshRate <= 0 { return "—" }
        let rounded = (currentRefreshRate * 10).rounded() / 10
        if rounded.truncatingRemainder(dividingBy: 1) == 0 {
            return "\(Int(rounded)) Hz"
        }
        return String(format: "%.2f Hz", currentRefreshRate)
    }

    static func == (lhs: DisplayItem, rhs: DisplayItem) -> Bool {
        lhs.id == rhs.id &&
        lhs.name == rhs.name &&
        lhs.isBuiltin == rhs.isBuiltin &&
        lhs.isEnabled == rhs.isEnabled &&
        lhs.isMain == rhs.isMain &&
        lhs.isMirrored == rhs.isMirrored &&
        lhs.mirrorMasterID == rhs.mirrorMasterID &&
        lhs.currentWidth == rhs.currentWidth &&
        lhs.currentHeight == rhs.currentHeight &&
        lhs.currentRefreshRate == rhs.currentRefreshRate &&
        lhs.isHiDPI == rhs.isHiDPI &&
        lhs.rotation == rhs.rotation &&
        lhs.supportsNotchToggle == rhs.supportsNotchToggle &&
        lhs.isNotchEnabled == rhs.isNotchEnabled &&
        abs(lhs.brightness - rhs.brightness) < 0.005 &&
        lhs.brightnessBackend == rhs.brightnessBackend &&
        lhs.supportsDDC == rhs.supportsDDC &&
        lhs.autoBrightnessEnabled == rhs.autoBrightnessEnabled &&
        lhs.resolutionOptions == rhs.resolutionOptions &&
        lhs.refreshRateOptions == rhs.refreshRateOptions
    }
}
