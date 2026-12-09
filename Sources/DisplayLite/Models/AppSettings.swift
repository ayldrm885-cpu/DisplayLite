import Foundation
import Combine
import CoreGraphics

final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    // MARK: - Uygulama (App)
    @Published var launchAtLogin: Bool {
        didSet {
            defaults.set(launchAtLogin, forKey: Keys.launchAtLogin)
            LaunchAtLogin.setEnabled(launchAtLogin)
        }
    }

    @Published var restoreDisplaysOnQuit: Bool {
        didSet { defaults.set(restoreDisplaysOnQuit, forKey: Keys.restoreDisplaysOnQuit) }
    }

    @Published var autoReenableBuiltinOnDisconnect: Bool {
        didSet { defaults.set(autoReenableBuiltinOnDisconnect, forKey: Keys.autoReenableBuiltinOnDisconnect) }
    }

    @Published var preferDDCWhenAvailable: Bool {
        didSet { defaults.set(preferDDCWhenAvailable, forKey: Keys.preferDDCWhenAvailable) }
    }

    // MARK: - Menü (Popover customization)
    @Published var showResolutionSlider: Bool {
        didSet { defaults.set(showResolutionSlider, forKey: Keys.showResolutionSlider) }
    }

    @Published var showQuickActions: Bool {
        didSet { defaults.set(showQuickActions, forKey: Keys.showQuickActions) }
    }

    @Published var showRefreshRateRow: Bool {
        didSet { defaults.set(showRefreshRateRow, forKey: Keys.showRefreshRateRow) }
    }

    @Published var showRotationRow: Bool {
        didSet { defaults.set(showRotationRow, forKey: Keys.showRotationRow) }
    }

    @Published var showMirrorRow: Bool {
        didSet { defaults.set(showMirrorRow, forKey: Keys.showMirrorRow) }
    }

    @Published var showNotchToggle: Bool {
        didSet { defaults.set(showNotchToggle, forKey: Keys.showNotchToggle) }
    }

    @Published var showDisabledDisplaysInSettings: Bool {
        didSet { defaults.set(showDisabledDisplaysInSettings, forKey: Keys.showDisabledDisplaysInSettings) }
    }

    @Published var compactMenuMode: Bool {
        didSet { defaults.set(compactMenuMode, forKey: Keys.compactMenuMode) }
    }

    // MARK: - Dil & İlk Kurulum
    @Published var appLanguage: AppLanguage {
        didSet { defaults.set(appLanguage.rawValue, forKey: Keys.appLanguage) }
    }

    @Published var didDismissAccessibilityBanner: Bool {
        didSet { defaults.set(didDismissAccessibilityBanner, forKey: Keys.didDismissAccessibilityBanner) }
    }

    @Published var didPromptAccessibilityOnLaunch: Bool {
        didSet { defaults.set(didPromptAccessibilityOnLaunch, forKey: Keys.didPromptAccessibilityOnLaunch) }
    }

    // MARK: - Klavye & Parlaklık OSD
    @Published var enableGlobalHotkeys: Bool {
        didSet {
            defaults.set(enableGlobalHotkeys, forKey: Keys.enableGlobalHotkeys)
            NotificationCenter.default.post(name: .hotkeysSettingsChanged, object: nil)
        }
    }

    @Published var interceptBrightnessKeys: Bool {
        didSet {
            defaults.set(interceptBrightnessKeys, forKey: Keys.interceptBrightnessKeys)
            NotificationCenter.default.post(name: .brightnessKeysSettingChanged, object: nil)
        }
    }

    @Published var showBrightnessOSD: Bool {
        didSet { defaults.set(showBrightnessOSD, forKey: Keys.showBrightnessOSD) }
    }

    private enum Keys {
        static let launchAtLogin = "launchAtLogin"
        static let restoreDisplaysOnQuit = "restoreDisplaysOnQuit"
        static let autoReenableBuiltinOnDisconnect = "autoReenableBuiltinOnDisconnect"
        static let preferDDCWhenAvailable = "preferDDCWhenAvailable"
        static let showResolutionSlider = "showResolutionSlider"
        static let showQuickActions = "showQuickActions"
        static let showRefreshRateRow = "showRefreshRateRow"
        static let showRotationRow = "showRotationRow"
        static let showMirrorRow = "showMirrorRow"
        static let showNotchToggle = "showNotchToggle"
        static let showDisabledDisplaysInSettings = "showDisabledDisplaysInSettings"
        static let compactMenuMode = "compactMenuMode"
        static let enableGlobalHotkeys = "enableGlobalHotkeys"
        static let interceptBrightnessKeys = "interceptBrightnessKeys"
        static let showBrightnessOSD = "showBrightnessOSD"
        static let appLanguage = "appLanguage"
        static let didDismissAccessibilityBanner = "didDismissAccessibilityBanner"
        static let didPromptAccessibilityOnLaunch = "didPromptAccessibilityOnLaunch"
    }

    private init() {
        defaults.register(defaults: [
            Keys.launchAtLogin: false,
            Keys.restoreDisplaysOnQuit: true,
            Keys.autoReenableBuiltinOnDisconnect: true,
            Keys.preferDDCWhenAvailable: true,
            Keys.showResolutionSlider: true,
            Keys.showQuickActions: true,
            Keys.showRefreshRateRow: true,
            Keys.showRotationRow: true,
            Keys.showMirrorRow: true,
            Keys.showNotchToggle: true,
            Keys.showDisabledDisplaysInSettings: true,
            Keys.compactMenuMode: false,
            Keys.enableGlobalHotkeys: true,
            Keys.interceptBrightnessKeys: true,
            Keys.showBrightnessOSD: true,
            Keys.appLanguage: AppLanguage.system.rawValue,
            Keys.didDismissAccessibilityBanner: false,
            Keys.didPromptAccessibilityOnLaunch: false
        ])

        self.launchAtLogin = LaunchAtLogin.isEnabled
        self.restoreDisplaysOnQuit = defaults.bool(forKey: Keys.restoreDisplaysOnQuit)
        self.autoReenableBuiltinOnDisconnect = defaults.bool(forKey: Keys.autoReenableBuiltinOnDisconnect)
        self.preferDDCWhenAvailable = defaults.bool(forKey: Keys.preferDDCWhenAvailable)
        self.showResolutionSlider = defaults.bool(forKey: Keys.showResolutionSlider)
        self.showQuickActions = defaults.bool(forKey: Keys.showQuickActions)
        self.showRefreshRateRow = defaults.bool(forKey: Keys.showRefreshRateRow)
        self.showRotationRow = defaults.bool(forKey: Keys.showRotationRow)
        self.showMirrorRow = defaults.bool(forKey: Keys.showMirrorRow)
        self.showNotchToggle = defaults.bool(forKey: Keys.showNotchToggle)
        self.showDisabledDisplaysInSettings = defaults.bool(forKey: Keys.showDisabledDisplaysInSettings)
        self.compactMenuMode = defaults.bool(forKey: Keys.compactMenuMode)
        self.enableGlobalHotkeys = defaults.bool(forKey: Keys.enableGlobalHotkeys)
        self.interceptBrightnessKeys = defaults.bool(forKey: Keys.interceptBrightnessKeys)
        self.showBrightnessOSD = defaults.bool(forKey: Keys.showBrightnessOSD)
        self.appLanguage = AppLanguage(rawValue: defaults.string(forKey: Keys.appLanguage) ?? "system") ?? .system
        self.didDismissAccessibilityBanner = defaults.bool(forKey: Keys.didDismissAccessibilityBanner)
        self.didPromptAccessibilityOnLaunch = defaults.bool(forKey: Keys.didPromptAccessibilityOnLaunch)
    }

    // Per-display brightness memory (for Gamma LUT displays)
    func savedGammaBrightness(for displayID: CGDirectDisplayID) -> Double? {
        let key = "gammaBrightness_\(displayID)"
        guard defaults.object(forKey: key) != nil else { return nil }
        return defaults.double(forKey: key)
    }

    func saveGammaBrightness(_ value: Double, for displayID: CGDirectDisplayID) {
        defaults.set(value, forKey: "gammaBrightness_\(displayID)")
    }

    // Per-display max nit calibration
    func customMaxNits(for displayID: CGDirectDisplayID) -> Int? {
        let key = "customMaxNits_\(displayID)"
        guard defaults.object(forKey: key) != nil else { return nil }
        let val = defaults.integer(forKey: key)
        return val > 50 ? val : nil
    }

    func setCustomMaxNits(_ nits: Int, for displayID: CGDirectDisplayID) {
        defaults.set(max(100, min(2000, nits)), forKey: "customMaxNits_\(displayID)")
    }
}

extension Notification.Name {
    static let hotkeysSettingsChanged = Notification.Name("DisplayLite.hotkeysSettingsChanged")
    static let brightnessKeysSettingChanged = Notification.Name("DisplayLite.brightnessKeysSettingChanged")
}
