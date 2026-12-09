import Foundation
import AppKit
import CoreGraphics
import Combine
import IOKit.pwr_mgt

private struct DisabledDisplaySnapshot: Codable, Equatable {
    let id: CGDirectDisplayID
    let name: String
    let isBuiltin: Bool
    let width: Int
    let height: Int
    let savedBrightness: Double?
}

final class DisplayManager: ObservableObject {
    static let shared = DisplayManager()

    @Published private(set) var displays: [DisplayItem] = []
    @Published var statusBanner: String?

    private var modesByDisplay: [CGDirectDisplayID: [DisplayModeRecord]] = [:]
    private var disabledSnapshots: [CGDirectDisplayID: DisabledDisplaySnapshot] = [:]
    private var ddcProbedIDs: Set<CGDirectDisplayID> = []
    private var reconfigWorkItem: DispatchWorkItem?
    private var bannerWorkItem: DispatchWorkItem?
    private var brightnessPollTimer: Timer?
    private var safetyWatchdogTimer: Timer?
    private var appNapActivity: NSObjectProtocol?
    private var isRegisteredForReconfig = false
    private var isRestoring = false

    private let disabledStoreKey = "DisplayLite.disabledDisplays"

    private init() {
        HardwareDisplayProbe.log("DisplayLite started. Hardware external displays: \(HardwareDisplayProbe.connectedExternalHardwareNames())")
        loadDisabledSnapshots()
        registerReconfigurationCallback()
        registerSystemNotifications()
        refreshDisplays()
        startLightweightBrightnessSync()
        updateSafetyWatchdogState()
    }

    deinit {
        brightnessPollTimer?.invalidate()
        safetyWatchdogTimer?.invalidate()
        endAppNapAssertion()
    }

    // MARK: - Public Actions

    func refreshDisplays(probeDDC: Bool = true) {
        let onlineIDs = Self.getOnlineDisplayIDs()
        let activeIDs = Set(Self.getActiveDisplayIDs())

        // If a previously disabled display came back online & active on its own, clean up snapshot.
        for id in activeIDs where Self.isRealPhysicalDisplay(id) && CGDisplayIsActive(id) != 0 {
            if let snap = disabledSnapshots[id] {
                disabledSnapshots.removeValue(forKey: id)
                HardwareDisplayProbe.log("Display \(id) (\(snap.name)) detected back online & active; cleared disabled snapshot.")
                if snap.isBuiltin, let savedB = snap.savedBrightness, savedB > 0.05 {
                    var cur: Float = 0
                    if PrivateAPIs.getBrightness?(id, &cur) == 0, cur < 0.05 {
                        _ = PrivateAPIs.setBrightness?(id, Float(savedB))
                    }
                }
            }
        }
        saveDisabledSnapshots()
        updateSafetyWatchdogState()

        // Safety recovery: if any built-in display is disabled and NO real external display remains, restore immediately!
        if shouldAutoRestoreBuiltin() {
            forceRestoreBuiltinAndDisabled(reason: "Harici monitör bağlantısı kesildiği için dahili ekran otomatik açıldı.")
            return
        }

        var items: [DisplayItem] = []
        var seenIDs = Set<CGDirectDisplayID>()

        for id in onlineIDs {
            guard Self.isRealPhysicalDisplay(id) else { continue }
            seenIDs.insert(id)
            let item = buildDisplayItem(for: id, isEnabled: true)
            items.append(item)
        }

        // Append disabled displays remembered by DisplayLite so the user can toggle them back ON!
        for (id, snap) in disabledSnapshots where !seenIDs.contains(id) {
            let maxNits = AppSettings.shared.customMaxNits(for: id) ?? HardwareDisplayProbe.defaultMaxNits(for: snap.name, isBuiltin: snap.isBuiltin)
            let item = DisplayItem(
                id: id,
                name: snap.name,
                isBuiltin: snap.isBuiltin,
                isEnabled: false,
                isMain: false,
                isMirrored: false,
                mirrorMasterID: nil,
                currentWidth: snap.width,
                currentHeight: snap.height,
                currentPixelWidth: snap.width,
                currentPixelHeight: snap.height,
                currentRefreshRate: 0,
                isHiDPI: snap.isBuiltin,
                rotation: 0,
                canRotate: false,
                supportsNotchToggle: false,
                isNotchEnabled: false,
                brightness: snap.savedBrightness ?? 0.75,
                currentNits: 0,
                maxNits: maxNits,
                brightnessBackend: snap.isBuiltin ? .native : .gamma,
                supportsDDC: false,
                ddcVolume: nil,
                ddcContrast: nil,
                supportsAutoBrightness: false,
                autoBrightnessEnabled: false,
                resolutionOptions: [],
                refreshRateOptions: []
            )
            items.append(item)
        }

        // Built-in display first, then external displays alphabetically.
        items.sort { a, b in
            if a.isBuiltin != b.isBuiltin { return a.isBuiltin }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }

        DispatchQueue.main.async {
            self.displays = items
        }

        if probeDDC {
            probeExternalDDCIfNeeded(for: items)
        }
    }

    func setDisplayEnabled(_ id: CGDirectDisplayID, enabled: Bool) {
        guard let configureEnabled = PrivateAPIs.configureDisplayEnabled else {
            showBanner("Bu macOS sürümünde ekran kapatma API'si bulunamadı.")
            return
        }

        if !enabled {
            let activeOnline = Self.getRealActiveDisplayIDs().filter { CGDisplayMirrorsDisplay($0) == kCGNullDirectDisplay }
            let enabledCount = displays.filter { $0.isEnabled && !$0.isMirrored }.count
            if activeOnline.count <= 1 || enabledCount <= 1 {
                showBanner("Son açık ekran kapatılamaz — en az bir ekran aktif kalmalı.")
                refreshDisplays(probeDDC: false)
                return
            }

            if CGDisplayIsBuiltin(id) != 0 {
                Task { @MainActor in
                    if XDRBoostController.shared.isEnabled {
                        XDRBoostController.shared.disable()
                    }
                }
            }

            if CGDisplayIsMain(id) != 0,
               let fallback = displays.first(where: { $0.id != id && $0.isEnabled && !$0.isMirrored }) {
                setMainDisplay(fallback.id, refreshAfter: false)
            }

            if let current = displays.first(where: { $0.id == id }) {
                disabledSnapshots[id] = DisabledDisplaySnapshot(
                    id: id,
                    name: current.name,
                    isBuiltin: current.isBuiltin,
                    width: current.currentWidth,
                    height: current.currentHeight,
                    savedBrightness: current.brightness
                )
                saveDisabledSnapshots()
            }

            HardwareDisplayProbe.log("Disabling display \(id). External HW: \(HardwareDisplayProbe.connectedExternalHardwareNames())")

            var config: CGDisplayConfigRef?
            guard CGBeginDisplayConfiguration(&config) == .success else {
                showBanner("Ekran yapılandırması başlatılamadı.")
                return
            }
            let err = configureEnabled(config, id, false)
            if err == .success {
                let completeErr = CGCompleteDisplayConfiguration(config, .forSession)
                HardwareDisplayProbe.log("Disabled display \(id) result=\(completeErr.rawValue)")
                if completeErr != .success {
                    disabledSnapshots.removeValue(forKey: id)
                    saveDisabledSnapshots()
                    showBanner("Ekran kapatılamadı (hata: \(completeErr.rawValue)).")
                }
            } else {
                CGCancelDisplayConfiguration(config)
                disabledSnapshots.removeValue(forKey: id)
                saveDisabledSnapshots()
                showBanner("Ekran kapatma desteklenmedi (hata: \(err.rawValue)).")
            }

            updateSafetyWatchdogState()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                self.refreshDisplays(probeDDC: false)
            }
        } else {
            let savedBrightness = disabledSnapshots[id]?.savedBrightness
            let isBuiltin = disabledSnapshots[id]?.isBuiltin ?? (CGDisplayIsBuiltin(id) != 0)
            HardwareDisplayProbe.log("Manually enabling display \(id)")
            enableDisplayIDs([id], wakeBacklight: true, alsoRestorePermanent: false)
            disabledSnapshots.removeValue(forKey: id)
            saveDisabledSnapshots()
            updateSafetyWatchdogState()

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                if isBuiltin, let savedB = savedBrightness, savedB > 0.05 {
                    var cur: Float = 0
                    if PrivateAPIs.getBrightness?(id, &cur) == 0, cur < 0.05 {
                        _ = PrivateAPIs.setBrightness?(id, Float(savedB))
                    }
                }
                self.refreshDisplays(probeDDC: false)
            }
        }
    }

    func toggleBuiltinDisplay() {
        if let builtin = displays.first(where: { $0.isBuiltin }) {
            setDisplayEnabled(builtin.id, enabled: !builtin.isEnabled)
        } else {
            setDisplayEnabled(1, enabled: true)
        }
    }

    func restoreAllDisplays(silent: Bool = false) {
        let savedSnaps = disabledSnapshots
        let idsToRestore = Array(savedSnaps.keys)
        let targetIDs = idsToRestore.isEmpty ? [CGDirectDisplayID(1)] : idsToRestore

        HardwareDisplayProbe.log("restoreAllDisplays targetIDs=\(targetIDs)")
        enableDisplayIDs(targetIDs, wakeBacklight: true, alsoRestorePermanent: true)
        disabledSnapshots.removeAll()
        saveDisabledSnapshots()
        updateSafetyWatchdogState()

        if !silent {
            showBanner("Tüm kapalı ekranlar yeniden açıldı.")
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            for (id, snap) in savedSnaps where snap.isBuiltin {
                if let savedB = snap.savedBrightness, savedB > 0.05 {
                    var cur: Float = 0
                    if PrivateAPIs.getBrightness?(id, &cur) == 0, cur < 0.05 {
                        _ = PrivateAPIs.setBrightness?(id, Float(savedB))
                    }
                }
            }
            self.refreshDisplays(probeDDC: false)
        }
    }

    // MARK: - Cursor-Aware Brightness Key Handling & OSD

    func displayUnderMouseCursor() -> DisplayItem? {
        let enabled = displays.filter { $0.isEnabled }
        if enabled.count == 1 { return enabled.first }

        let mouseLoc = NSEvent.mouseLocation
        for screen in NSScreen.screens {
            if NSMouseInRect(mouseLoc, screen.frame, false),
               let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value,
               let match = enabled.first(where: { $0.id == id }) {
                return match
            }
        }
        return enabled.first(where: { $0.isMain }) ?? enabled.first
    }

    func stepBrightnessForCursorDisplay(delta: Double) {
        guard let target = displayUnderMouseCursor() else { return }
        let newVal = max(0.0, min(1.0, target.brightness + delta))
        setBrightness(newVal, for: target.id, showOSD: true)
    }

    // MARK: - Bulletproof Auto-Recovery Engine

    private func shouldAutoRestoreBuiltin() -> Bool {
        guard AppSettings.shared.autoReenableBuiltinOnDisconnect,
              !disabledSnapshots.isEmpty else { return false }

        let hasDisabledBuiltin = disabledSnapshots.values.contains(where: { $0.isBuiltin })

        // Check 1 (Hardware Authoritative!): AppleCLCD2 IORegistry external monitors!
        // Even if macOS WindowServer spawns a fake headless virtual display, IORegistry immediately drops unplugged HDMI/DP monitors!
        let hwExternals = HardwareDisplayProbe.connectedExternalHardwareNames()
        if hasDisabledBuiltin && hwExternals.isEmpty {
            HardwareDisplayProbe.log("Auto-restore trigger: AppleCLCD2 IORegistry reports 0 external monitors! Online CG IDs=\(Self.getOnlineDisplayIDs())")
            return true
        }

        // Check 2: CoreGraphics real physical external displays (filtering out headless virtual displays)
        let realExternalOnline = Self.getRealOnlineDisplayIDs().filter { CGDisplayIsBuiltin($0) == 0 }
        let realExternalActive = Self.getRealActiveDisplayIDs().filter { CGDisplayIsBuiltin($0) == 0 }

        if hasDisabledBuiltin && (realExternalOnline.isEmpty || realExternalActive.isEmpty) {
            HardwareDisplayProbe.log("Auto-restore trigger: CG real external online=\(realExternalOnline) active=\(realExternalActive)")
            return true
        }

        // Check 3: Zero real active displays total
        if Self.getRealActiveDisplayIDs().isEmpty || NSScreen.screens.isEmpty {
            HardwareDisplayProbe.log("Auto-restore trigger: 0 active displays total.")
            return true
        }

        return false
    }

    private func forceRestoreBuiltinAndDisabled(reason: String? = nil) {
        guard !isRestoring else { return }
        isRestoring = true

        let savedSnaps = disabledSnapshots
        var targetIDs = Array(savedSnaps.keys)
        if !targetIDs.contains(1) && savedSnaps.values.contains(where: { $0.isBuiltin }) {
            targetIDs.append(1)
        }

        HardwareDisplayProbe.log("forceRestoreBuiltinAndDisabled start. targetIDs=\(targetIDs)")

        // Attempt 1 (Immediate): CGSConfigureDisplayEnabled(true) + wake backlight
        enableDisplayIDs(targetIDs, wakeBacklight: true, alsoRestorePermanent: false)

        // Attempt 2 (+0.45s): If still inactive, invoke CGRestorePermanentDisplayConfiguration + re-enable
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self else { return }
            let stillOff = targetIDs.filter { CGDisplayIsActive($0) == 0 }
            HardwareDisplayProbe.log("forceRestore attempt 2 (+0.45s). stillOff=\(stillOff)")
            if !stillOff.isEmpty {
                self.enableDisplayIDs(stillOff, wakeBacklight: true, alsoRestorePermanent: true)
            }
        }

        // Attempt 3 (+1.2s): Final check + restore brightness + refresh UI
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self else { return }
            let stillOff = targetIDs.filter { CGDisplayIsActive($0) == 0 }
            HardwareDisplayProbe.log("forceRestore attempt 3 (+1.2s). stillOff=\(stillOff)")
            if !stillOff.isEmpty {
                self.enableDisplayIDs(stillOff, wakeBacklight: true, alsoRestorePermanent: true)
            }

            for (id, snap) in savedSnaps where snap.isBuiltin {
                if let savedB = snap.savedBrightness, savedB > 0.05 {
                    var cur: Float = 0
                    if PrivateAPIs.getBrightness?(id, &cur) == 0, cur < 0.08 {
                        _ = PrivateAPIs.setBrightness?(id, Float(savedB))
                    }
                }
            }

            // Only clear snapshots for displays that actually came back active!
            for id in targetIDs {
                if CGDisplayIsActive(id) != 0 {
                    self.disabledSnapshots.removeValue(forKey: id)
                }
            }
            self.saveDisabledSnapshots()
            self.updateSafetyWatchdogState()
            self.isRestoring = false
            self.refreshDisplays(probeDDC: true)
            if let reason {
                self.showBanner(reason)
            }
        }
    }

    private func enableDisplayIDs(_ ids: [CGDirectDisplayID], wakeBacklight: Bool, alsoRestorePermanent: Bool) {
        guard let configureEnabled = PrivateAPIs.configureDisplayEnabled, !ids.isEmpty else { return }

        var config: CGDisplayConfigRef?
        let beginErr = CGBeginDisplayConfiguration(&config)
        if beginErr == .success {
            var anyOK = false
            for id in ids {
                let e = configureEnabled(config, id, true)
                HardwareDisplayProbe.log("CGSConfigureDisplayEnabled(\(id), true) -> \(e.rawValue)")
                if e == .success { anyOK = true }
            }
            if anyOK {
                let compErr = CGCompleteDisplayConfiguration(config, .forSession)
                HardwareDisplayProbe.log("CGCompleteDisplayConfiguration(.forSession) -> \(compErr.rawValue)")
            } else {
                CGCancelDisplayConfiguration(config)
            }
        } else {
            HardwareDisplayProbe.log("CGBeginDisplayConfiguration failed -> \(beginErr.rawValue)")
        }

        if alsoRestorePermanent {
            CGRestorePermanentDisplayConfiguration()
            HardwareDisplayProbe.log("Called CGRestorePermanentDisplayConfiguration()")
        }

        if wakeBacklight {
            wakeDisplayBacklight()
        }
    }

    private func wakeDisplayBacklight() {
        var assertionID: IOPMAssertionID = 0
        IOPMAssertionDeclareUserActivity(
            "DisplayLite waking built-in display" as CFString,
            kIOPMUserActiveLocal,
            &assertionID
        )
    }

    private func beginAppNapAssertionIfNeeded() {
        guard appNapActivity == nil else { return }
        appNapActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
            reason: "DisplayLite monitoring external display while built-in display is disabled"
        )
    }

    private func endAppNapAssertion() {
        if let act = appNapActivity {
            ProcessInfo.processInfo.endActivity(act)
            appNapActivity = nil
        }
    }

    private func updateSafetyWatchdogState() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.disabledSnapshots.isEmpty {
                self.safetyWatchdogTimer?.invalidate()
                self.safetyWatchdogTimer = nil
                self.endAppNapAssertion()
            } else {
                self.beginAppNapAssertionIfNeeded()
                if self.safetyWatchdogTimer == nil {
                    // Runs every 0.8s while a display is disabled (never throttled thanks to App Nap assertion!)
                    let timer = Timer(timeInterval: 0.8, repeats: true) { [weak self] _ in
                        guard let self else { return }
                        if self.shouldAutoRestoreBuiltin() {
                            self.forceRestoreBuiltinAndDisabled(reason: "Harici monitör algılanmadı, dahili ekran geri açıldı.")
                        }
                    }
                    RunLoop.main.add(timer, forMode: .common)
                    self.safetyWatchdogTimer = timer
                }
            }
        }
    }

    private func registerSystemNotifications() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            if self.shouldAutoRestoreBuiltin() {
                self.forceRestoreBuiltinAndDisabled(reason: "Harici monitör ayrıldığı için dahili ekran otomatik açıldı.")
            } else {
                self.scheduleReconfigurationRefresh(flags: [])
            }
        }

        let wsCenter = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification
        ] {
            wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    if self.shouldAutoRestoreBuiltin() {
                        self.forceRestoreBuiltinAndDisabled(reason: "Sistem uyandı, harici monitör olmadığı için dahili ekran açıldı.")
                    } else {
                        self.refreshDisplays(probeDDC: true)
                    }
                }
            }
        }
    }

    // MARK: - Brightness, Resolution, Refresh, Notch, Rotation, Mirroring, Main

    func setBrightness(_ value: Double, for id: CGDirectDisplayID, showOSD: Bool = false) {
        let clamped = Swift.max(0.0, Swift.min(1.0, value))
        guard let idx = displays.firstIndex(where: { $0.id == id }) else { return }
        let item = displays[idx]

        if item.isBuiltin {
            _ = PrivateAPIs.setBrightness?(id, Float(clamped))
        } else if item.supportsDDC && AppSettings.shared.preferDDCWhenAvailable {
            let ddcVal = Int((clamped * 100.0).rounded())
            DDCController.shared.writeVCPAsync(for: id, displayName: item.name, code: .brightness, value: ddcVal)
            if GammaController.shared.currentLevel(for: id) < 0.99 {
                GammaController.shared.restoreOriginal(for: id)
            }
        } else {
            let gammaLevel = 0.12 + clamped * 0.88
            GammaController.shared.setBrightness(clamped >= 0.995 ? 1.0 : gammaLevel, for: id)
            AppSettings.shared.saveGammaBrightness(clamped, for: id)
        }

        let nits = HardwareDisplayProbe.computeNits(brightness: clamped, isBuiltin: item.isBuiltin, maxNits: item.maxNits)
        displays[idx].brightness = clamped
        displays[idx].currentNits = nits

        if showOSD && AppSettings.shared.showBrightnessOSD {
            BrightnessOSDController.shared.show(
                displayID: id,
                displayName: item.name,
                brightness: clamped,
                nits: nits
            )
        }
    }

    func setCustomMaxNits(_ nits: Int, for id: CGDirectDisplayID) {
        AppSettings.shared.setCustomMaxNits(nits, for: id)
        if let idx = displays.firstIndex(where: { $0.id == id }) {
            displays[idx].maxNits = nits
            displays[idx].currentNits = HardwareDisplayProbe.computeNits(
                brightness: displays[idx].brightness,
                isBuiltin: displays[idx].isBuiltin,
                maxNits: nits
            )
        }
    }

    func setAutoBrightness(_ enabled: Bool, for id: CGDirectDisplayID) {
        guard let setFn = PrivateAPIs.setAutoBrightness else { return }
        _ = setFn(id, enabled)
        if let idx = displays.firstIndex(where: { $0.id == id }) {
            displays[idx].autoBrightnessEnabled = enabled
        }
    }

    func setResolution(_ option: DisplayResolutionOption, for id: CGDirectDisplayID) {
        guard let records = modesByDisplay[id] else { return }
        let currentHz = displays.first(where: { $0.id == id })?.currentRefreshRate ?? 60.0

        let matching = records.filter {
            $0.width == option.width && $0.height == option.height && $0.isHiDPI == option.isHiDPI
        }
        guard let best = pickBestRefreshMode(from: matching, preferredHz: currentHz) else { return }
        applyMode(best.cgMode, to: id)
    }

    func setHiDPI(_ enabled: Bool, for id: CGDirectDisplayID) {
        guard let records = modesByDisplay[id],
              let current = displays.first(where: { $0.id == id }) else { return }

        let matching = records.filter { $0.isHiDPI == enabled }
        guard !matching.isEmpty else {
            showBanner(enabled ? "Bu ekran için HiDPI modu bulunamadı." : "Bu ekran için standart (LoDPI) mod bulunamadı.")
            return
        }

        let exact = matching.filter { $0.width == current.currentWidth && $0.height == current.currentHeight }
        let pool = exact.isEmpty
            ? matching.sorted { abs($0.width - current.currentWidth) < abs($1.width - current.currentWidth) }
            : exact

        let targetWidth = pool.first!.width
        let targetHeight = pool.first!.height
        let sameSize = pool.filter { $0.width == targetWidth && $0.height == targetHeight }
        if let best = pickBestRefreshMode(from: sameSize, preferredHz: current.currentRefreshRate) {
            applyMode(best.cgMode, to: id)
        }
    }

    func setNotchEnabled(_ enabled: Bool, for id: CGDirectDisplayID) {
        guard let records = modesByDisplay[id],
              let current = displays.first(where: { $0.id == id }) else { return }

        let sameWidth = records.filter { $0.width == current.currentWidth && $0.isHiDPI == current.isHiDPI }
        let heights = Set(sameWidth.map { $0.height }).sorted()
        guard heights.count >= 2 else { return }

        let targetHeight = enabled ? heights.last! : heights.first!
        let candidates = sameWidth.filter { $0.height == targetHeight }
        if let best = pickBestRefreshMode(from: candidates, preferredHz: current.currentRefreshRate) {
            applyMode(best.cgMode, to: id)
        }
    }

    func setRefreshRate(_ hz: Double, for id: CGDirectDisplayID) {
        guard let records = modesByDisplay[id],
              let current = displays.first(where: { $0.id == id }) else { return }

        let sameRes = records.filter {
            $0.width == current.currentWidth &&
            $0.height == current.currentHeight &&
            $0.isHiDPI == current.isHiDPI
        }
        guard let best = sameRes.min(by: { abs($0.refreshRate - hz) < abs($1.refreshRate - hz) }) else { return }
        applyMode(best.cgMode, to: id)
    }

    func setRotation(_ degrees: Int, for id: CGDirectDisplayID) {
        if PrivateAPIs.setDisplayRotation(id, degrees: degrees) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                self.refreshDisplays(probeDDC: false)
            }
        } else {
            showBanner("Bu ekran için döndürme desteklenmiyor.")
        }
    }

    func setMainDisplay(_ targetID: CGDirectDisplayID, refreshAfter: Bool = true) {
        let activeIDs = Self.getRealActiveDisplayIDs().filter { CGDisplayMirrorsDisplay($0) == kCGNullDirectDisplay }
        guard activeIDs.contains(targetID) else { return }

        let targetBounds = CGDisplayBounds(targetID)
        let dx = -Int32(targetBounds.origin.x.rounded())
        let dy = -Int32(targetBounds.origin.y.rounded())

        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success else { return }
        for id in activeIDs {
            let b = CGDisplayBounds(id)
            let newX = Int32(b.origin.x.rounded()) + dx
            let newY = Int32(b.origin.y.rounded()) + dy
            CGConfigureDisplayOrigin(config, id, newX, newY)
        }
        CGCompleteDisplayConfiguration(config, .permanently)

        if refreshAfter {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                self.refreshDisplays(probeDDC: false)
            }
        }
    }

    func cycleMainDisplay() {
        let active = displays.filter { $0.isEnabled && !$0.isMirrored }
        guard active.count > 1,
              let currentIdx = active.firstIndex(where: { $0.isMain }) else { return }
        let next = active[(currentIdx + 1) % active.count]
        setMainDisplay(next.id)
    }

    func setMirroring(for id: CGDirectDisplayID, masterID: CGDirectDisplayID?) {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success else { return }
        let target = masterID ?? kCGNullDirectDisplay
        CGConfigureDisplayMirrorOfDisplay(config, id, target)
        CGCompleteDisplayConfiguration(config, .permanently)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            self.refreshDisplays(probeDDC: false)
        }
    }

    func showBanner(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.statusBanner = message
            self.bannerWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                self?.statusBanner = nil
            }
            self.bannerWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: item)
        }
    }

    func handleApplicationWillTerminate() {
        safetyWatchdogTimer?.invalidate()
        endAppNapAssertion()
        if AppSettings.shared.restoreDisplaysOnQuit && !disabledSnapshots.isEmpty {
            let ids = Array(disabledSnapshots.keys)
            enableDisplayIDs(ids, wakeBacklight: true, alsoRestorePermanent: true)
            disabledSnapshots.removeAll()
            saveDisabledSnapshots()
        }
        GammaController.shared.restoreAll()
    }

    // MARK: - Private Builders & Helpers

    private func buildDisplayItem(for id: CGDirectDisplayID, isEnabled: Bool) -> DisplayItem {
        let isBuiltin = CGDisplayIsBuiltin(id) != 0
        let isMain = CGDisplayIsMain(id) != 0
        let mirrorMaster = CGDisplayMirrorsDisplay(id)
        let isMirrored = mirrorMaster != kCGNullDirectDisplay

        let name: String = {
            if isBuiltin { return L10n.tr("Dahili Ekran", en: "Built-in Display") }
            if let screen = NSScreen.screens.first(where: {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
            }) {
                return screen.localizedName
            }
            return L10n.tr("Harici Ekran \(id)", en: "External Display \(id)")
        }()

        let currentMode = CGDisplayCopyDisplayMode(id)
        let curW = currentMode?.width ?? Int(CGDisplayPixelsWide(id))
        let curH = currentMode?.height ?? Int(CGDisplayPixelsHigh(id))
        let curPW = currentMode?.pixelWidth ?? curW
        let curPH = currentMode?.pixelHeight ?? curH
        let curHz = currentMode?.refreshRate ?? 60.0
        let curHiDPI = curPW > curW

        let rotation = Int(CGDisplayRotation(id).rounded())
        let canRotate = PrivateAPIs.canRotateDisplay(id)

        let opts = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        let rawModes = (CGDisplayCopyAllDisplayModes(id, opts) as? [CGDisplayMode]) ?? []
        let records: [DisplayModeRecord] = rawModes.compactMap { m in
            guard m.isUsableForDesktopGUI() else { return nil }
            return DisplayModeRecord(
                cgMode: m,
                width: m.width,
                height: m.height,
                pixelWidth: m.pixelWidth,
                pixelHeight: m.pixelHeight,
                refreshRate: m.refreshRate,
                isHiDPI: m.pixelWidth > m.width
            )
        }
        modesByDisplay[id] = records

        var supportsNotch = false
        var isNotchEnabled = false
        if isBuiltin {
            let sameWidthHeights = Set(records.filter { $0.width == curW && $0.isHiDPI == curHiDPI }.map { $0.height }).sorted()
            if sameWidthHeights.count >= 2, let minH = sameWidthHeights.first, let maxH = sameWidthHeights.last, maxH - minH > 10 {
                supportsNotch = true
                isNotchEnabled = (curH == maxH)
            }
        }

        let resolutionOptions = buildResolutionOptions(from: records, preferredHiDPI: curHiDPI, isBuiltin: isBuiltin, preferNotch: isNotchEnabled)

        let hzValues = Set(
            records
                .filter { $0.width == curW && $0.height == curH && $0.isHiDPI == curHiDPI && $0.refreshRate > 0 }
                .map { ($0.refreshRate * 100).rounded() / 100 }
        ).sorted(by: >)

        var brightness: Double = 1.0
        var backend: BrightnessBackend = isBuiltin ? .native : .gamma
        var supportsAutoB = false
        var autoB = false
        let supportsDDC = DDCController.shared.isDDCSupported(for: id)

        if isBuiltin {
            var b: Float = 0.75
            if PrivateAPIs.getBrightness?(id, &b) == 0 {
                brightness = Double(b)
            }
            var ab = false
            if PrivateAPIs.getAutoBrightness?(id, &ab) == 0 {
                supportsAutoB = true
                autoB = ab
            }
        } else if supportsDDC && AppSettings.shared.preferDDCWhenAvailable {
            backend = .ddc
            if let existing = displays.first(where: { $0.id == id }) {
                brightness = existing.brightness
            }
        } else {
            backend = .gamma
            brightness = AppSettings.shared.savedGammaBrightness(for: id) ?? 1.0
            // Only apply saved Gamma LUT if we already know DDC isn't supported (or user disabled DDC)
            let ddcAlreadyRuledOut = !AppSettings.shared.preferDDCWhenAvailable || ddcProbedIDs.contains(id)
            if ddcAlreadyRuledOut && brightness < 0.995 {
                let gammaLevel = 0.12 + brightness * 0.88
                GammaController.shared.setBrightness(gammaLevel, for: id)
            }
        }

        let maxNits = AppSettings.shared.customMaxNits(for: id) ?? HardwareDisplayProbe.defaultMaxNits(for: name, isBuiltin: isBuiltin)
        let curNits = HardwareDisplayProbe.computeNits(brightness: brightness, isBuiltin: isBuiltin, maxNits: maxNits)

        return DisplayItem(
            id: id,
            name: name,
            isBuiltin: isBuiltin,
            isEnabled: isEnabled,
            isMain: isMain,
            isMirrored: isMirrored,
            mirrorMasterID: isMirrored ? mirrorMaster : nil,
            currentWidth: curW,
            currentHeight: curH,
            currentPixelWidth: curPW,
            currentPixelHeight: curPH,
            currentRefreshRate: curHz,
            isHiDPI: curHiDPI,
            rotation: rotation,
            canRotate: canRotate,
            supportsNotchToggle: supportsNotch,
            isNotchEnabled: isNotchEnabled,
            brightness: brightness,
            currentNits: curNits,
            maxNits: maxNits,
            brightnessBackend: backend,
            supportsDDC: supportsDDC,
            ddcVolume: nil,
            ddcContrast: nil,
            supportsAutoBrightness: supportsAutoB,
            autoBrightnessEnabled: autoB,
            resolutionOptions: resolutionOptions,
            refreshRateOptions: hzValues
        )
    }

    private func buildResolutionOptions(
        from records: [DisplayModeRecord],
        preferredHiDPI: Bool,
        isBuiltin: Bool,
        preferNotch: Bool
    ) -> [DisplayResolutionOption] {
        let filtered = records.filter { $0.isHiDPI == preferredHiDPI }
        let pool = filtered.isEmpty ? records : filtered

        var byKey: [String: DisplayResolutionOption] = [:]
        var heightsByWidth: [Int: Set<Int>] = [:]
        for r in pool {
            heightsByWidth[r.width, default: []].insert(r.height)
        }

        for r in pool {
            let heights = heightsByWidth[r.width]?.sorted() ?? [r.height]
            let isNotchPair = isBuiltin && heights.count >= 2
            let isNotchMode = isNotchPair && r.height == heights.last!

            if isNotchPair && isNotchMode != preferNotch {
                continue
            }

            let key = "\(r.width)x\(r.height)_\(r.isHiDPI)"
            if let existing = byKey[key] {
                if r.refreshRate > existing.maxRefreshRate {
                    byKey[key] = DisplayResolutionOption(
                        id: key,
                        width: r.width,
                        height: r.height,
                        pixelWidth: r.pixelWidth,
                        pixelHeight: r.pixelHeight,
                        isHiDPI: r.isHiDPI,
                        maxRefreshRate: r.refreshRate,
                        isNotchMode: isNotchMode
                    )
                }
            } else {
                byKey[key] = DisplayResolutionOption(
                    id: key,
                    width: r.width,
                    height: r.height,
                    pixelWidth: r.pixelWidth,
                    pixelHeight: r.pixelHeight,
                    isHiDPI: r.isHiDPI,
                    maxRefreshRate: r.refreshRate,
                    isNotchMode: isNotchMode
                )
            }
        }

        return byKey.values.sorted { a, b in
            if a.width != b.width { return a.width < b.width }
            return a.height < b.height
        }
    }

    private func pickBestRefreshMode(from candidates: [DisplayModeRecord], preferredHz: Double) -> DisplayModeRecord? {
        guard !candidates.isEmpty else { return nil }
        if preferredHz > 0 {
            if let exact = candidates.first(where: { abs($0.refreshRate - preferredHz) < 0.5 }) {
                return exact
            }
        }
        return candidates.max(by: { $0.refreshRate < $1.refreshRate })
    }

    private func applyMode(_ mode: CGDisplayMode, to id: CGDirectDisplayID) {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success else { return }
        CGConfigureDisplayWithDisplayMode(config, id, mode, nil)
        CGCompleteDisplayConfiguration(config, .permanently)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            self.refreshDisplays(probeDDC: false)
        }
    }

    private func probeExternalDDCIfNeeded(for items: [DisplayItem]) {
        for item in items where !item.isBuiltin && item.isEnabled && !ddcProbedIDs.contains(item.id) {
            ddcProbedIDs.insert(item.id)
            let displayID = item.id
            let displayName = item.name
            DispatchQueue.global(qos: .utility).async {
                let result = DDCController.shared.probeDDC(for: displayID, displayName: displayName)
                DispatchQueue.main.async {
                    if result.supported, let vcp = result.brightness {
                        if let idx = self.displays.firstIndex(where: { $0.id == displayID }) {
                            self.displays[idx].supportsDDC = true
                            if AppSettings.shared.preferDDCWhenAvailable {
                                // Clear any previous software Gamma dimming so hardware backlight runs pure
                                GammaController.shared.restoreOriginal(for: displayID)
                                AppSettings.shared.saveGammaBrightness(1.0, for: displayID)
                                self.displays[idx].brightnessBackend = .ddc
                                self.displays[idx].brightness = vcp.normalized
                                self.displays[idx].currentNits = HardwareDisplayProbe.computeNits(
                                    brightness: vcp.normalized,
                                    isBuiltin: false,
                                    maxNits: self.displays[idx].maxNits
                                )
                            }
                        }
                    } else if let saved = AppSettings.shared.savedGammaBrightness(for: displayID), saved < 0.995 {
                        let gammaLevel = 0.12 + saved * 0.88
                        GammaController.shared.setBrightness(gammaLevel, for: displayID)
                    }
                }
            }
        }
    }

    private func startLightweightBrightnessSync() {
        brightnessPollTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            for i in self.displays.indices where self.displays[i].isBuiltin && self.displays[i].isEnabled {
                var b: Float = 0
                if PrivateAPIs.getBrightness?(self.displays[i].id, &b) == 0 {
                    let val = Double(b)
                    if abs(self.displays[i].brightness - val) > 0.01 {
                        self.displays[i].brightness = val
                        self.displays[i].currentNits = HardwareDisplayProbe.computeNits(
                            brightness: val,
                            isBuiltin: true,
                            maxNits: self.displays[i].maxNits
                        )
                    }
                }
            }
        }
    }

    private func registerReconfigurationCallback() {
        guard !isRegisteredForReconfig else { return }
        isRegisteredForReconfig = true

        let callback: CGDisplayReconfigurationCallBack = { displayID, flags, _ in
            if flags.contains(.beginConfigurationFlag) { return }

            let rawFlags = flags.rawValue
            DispatchQueue.main.async {
                let mgr = DisplayManager.shared
                HardwareDisplayProbe.log("Reconfig callback: id=\(displayID) flags=\(rawFlags) hwExt=\(HardwareDisplayProbe.connectedExternalHardwareNames())")

                if !mgr.disabledSnapshots.isEmpty && AppSettings.shared.autoReenableBuiltinOnDisconnect {
                    if mgr.shouldAutoRestoreBuiltin() {
                        mgr.forceRestoreBuiltinAndDisabled(reason: "Harici monitör çıkarıldığı için dahili ekran otomatik açıldı.")
                        return
                    }
                }
                mgr.scheduleReconfigurationRefresh(flags: flags)
            }
        }
        CGDisplayRegisterReconfigurationCallback(callback, nil)
    }

    private func scheduleReconfigurationRefresh(flags: CGDisplayChangeSummaryFlags) {
        if flags.contains(.addFlag) || flags.contains(.removeFlag) {
            ddcProbedIDs.removeAll()
            DDCController.shared.invalidateCache()
        }

        reconfigWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.refreshDisplays(probeDDC: true)
        }
        reconfigWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    // MARK: - Persistence for Disabled Displays

    private func loadDisabledSnapshots() {
        guard let data = UserDefaults.standard.data(forKey: disabledStoreKey),
              let decoded = try? JSONDecoder().decode([CGDirectDisplayID: DisabledDisplaySnapshot].self, from: data) else {
            return
        }
        disabledSnapshots = decoded
    }

    private func saveDisabledSnapshots() {
        if let data = try? JSONEncoder().encode(disabledSnapshots) {
            UserDefaults.standard.set(data, forKey: disabledStoreKey)
        }
    }

    // MARK: - Static CoreGraphics Display Queries

    private static func isRealPhysicalDisplay(_ id: CGDirectDisplayID) -> Bool {
        guard CGDisplayIsOnline(id) != 0 else { return false }
        let vendor = CGDisplayVendorNumber(id)
        let model = CGDisplayModelNumber(id)
        // Reject macOS WindowServer headless / unknown virtual fallback displays
        if vendor == 0 || vendor == 0xFFFFFFFF || vendor == 0x756e6b6e { return false }
        if model == 0 || model == 0xFFFFFFFF || model == 0x717 { return false }
        if CGDisplayPixelsWide(id) == 0 || CGDisplayPixelsHigh(id) == 0 { return false }
        let mm = CGDisplayScreenSize(id)
        if mm.width < 50 || mm.height < 50 { return false }
        return true
    }

    private static func getOnlineDisplayIDs() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        guard count > 0 else { return [] }
        var list = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(count, &list, &count)
        return Array(list.prefix(Int(count)))
    }

    private static func getRealOnlineDisplayIDs() -> [CGDirectDisplayID] {
        getOnlineDisplayIDs().filter { isRealPhysicalDisplay($0) }
    }

    private static func getActiveDisplayIDs() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        guard count > 0 else { return [] }
        var list = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &list, &count)
        return Array(list.prefix(Int(count)))
    }

    private static func getRealActiveDisplayIDs() -> [CGDirectDisplayID] {
        getActiveDisplayIDs().filter { isRealPhysicalDisplay($0) && CGDisplayIsActive($0) != 0 }
    }
}
