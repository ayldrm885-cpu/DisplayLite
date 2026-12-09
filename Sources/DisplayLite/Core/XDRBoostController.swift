import AppKit
import Combine
import CoreGraphics
import Foundation
import Metal
import QuartzCore

/// Tiny 1×1-point click-through EDR trigger tucked behind the screen's top-left corner bezel.
/// Keeps macOS XDR/EDR headroom unlocked without any full-screen overlay or CoreImage blend filter,
/// completely eliminating white screens in Mission Control and during Space / App transitions.
/// Allocates zero GPU/Metal resources while disabled.
@MainActor
private final class MetalEDRTrigger {
    let displayID: CGDirectDisplayID
    private var panel: NSPanel?
    private var metalLayer: CAMetalLayer?
    private var commandQueue: MTLCommandQueue?
    private var lastFrame: NSRect = .zero

    init?(screen: NSScreen, displayID: CGDirectDisplayID, edrValue: Double) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            return nil
        }

        self.displayID = displayID
        self.commandQueue = queue

        let triggerRect = Self.cornerRect(for: screen)
        let panel = NSPanel(
            contentRect: triggerRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.isReleasedWhenClosed = false
        panel.sharingType = .none
        panel.animationBehavior = .none
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .stationary,
            .ignoresCycle,
            .fullScreenAuxiliary
        ]

        let view = NSView(frame: NSRect(origin: .zero, size: triggerRect.size))
        view.wantsLayer = true

        let layer = CAMetalLayer()
        layer.device = device
        layer.pixelFormat = .rgba16Float
        layer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
            ?? CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
        layer.wantsExtendedDynamicRangeContent = true
        layer.isOpaque = false
        layer.contentsScale = screen.backingScaleFactor
        layer.frame = view.bounds
        layer.drawableSize = CGSize(width: 1, height: 1)

        view.layer = layer
        panel.contentView = view
        panel.setFrame(triggerRect, display: true)
        panel.orderFrontRegardless()

        self.panel = panel
        self.metalLayer = layer
        self.lastFrame = triggerRect

        renderFrame(edrValue: edrValue)
    }

    /// Positions the 1×1 trigger at the display's top-left corner, physically hidden behind the
    /// rounded bezel corner on Liquid Retina XDR MacBooks and imperceptible on any display.
    private static func cornerRect(for screen: NSScreen) -> NSRect {
        NSRect(
            x: screen.frame.minX,
            y: screen.frame.maxY - 1.0,
            width: 1.0,
            height: 1.0
        )
    }

    func update(screen: NSScreen, edrValue: Double, forceOrderFront: Bool = false) {
        if let panel, let layer = metalLayer {
            let newRect = Self.cornerRect(for: screen)
            if lastFrame != newRect {
                panel.setFrame(newRect, display: true)
                panel.contentView?.frame = NSRect(origin: .zero, size: newRect.size)
                layer.frame = NSRect(origin: .zero, size: newRect.size)
                lastFrame = newRect
            }
            if layer.contentsScale != screen.backingScaleFactor {
                layer.contentsScale = screen.backingScaleFactor
            }
            if forceOrderFront || !panel.isVisible {
                panel.orderFrontRegardless()
            }
        }
        renderFrame(edrValue: edrValue)
    }

    func renderFrame(edrValue: Double) {
        guard let layer = metalLayer,
              let queue = commandQueue,
              let drawable = layer.nextDrawable() else { return }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store

        // Keep pixel intensity > 1.0 so macOS reliably opens & sustains EDR headroom.
        let value = max(1.05, edrValue)
        pass.colorAttachments[0].clearColor = MTLClearColor(red: value, green: value, blue: value, alpha: 1.0)

        guard let cmd = queue.makeCommandBuffer(),
              let encoder = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }

    func tearDown() {
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
        metalLayer = nil
        commandQueue = nil
    }
}

/// Captures, scales, and restores a 256-entry hardware display gamma transfer table.
/// NOTE: macOS WindowServer silently ignores or clips 1024-entry tables when scaled > 1.0;
/// passing 256 entries lets the display hardware interpolate cleanly into unlocked EDR headroom
/// post-compositor, so Mission Control, Spaces, and app transitions never flash white.
private struct DisplayGammaBaseline {
    static let tableSize: UInt32 = 256
    private static let boostedThreshold: CGGammaValue = 1.05

    let red: [CGGammaValue]
    let green: [CGGammaValue]
    let blue: [CGGammaValue]

    static func captureClean(for displayID: CGDirectDisplayID) -> DisplayGammaBaseline {
        var r = [CGGammaValue](repeating: 0, count: Int(tableSize))
        var g = [CGGammaValue](repeating: 0, count: Int(tableSize))
        var b = [CGGammaValue](repeating: 0, count: Int(tableSize))
        var sampleCount: UInt32 = 0

        let err = CGGetDisplayTransferByTable(displayID, tableSize, &r, &g, &b, &sampleCount)
        if err == .success && sampleCount == tableSize {
            let maxVal = max(r.max() ?? 0, g.max() ?? 0, b.max() ?? 0)
            if maxVal > boostedThreshold {
                // Recover an unboosted curve if a previous session exited abnormally while boosted,
                // without calling CGDisplayRestoreColorSyncSettings() (which would reset external monitors).
                return DisplayGammaBaseline(
                    red: r.map { $0 / maxVal },
                    green: g.map { $0 / maxVal },
                    blue: b.map { $0 / maxVal }
                )
            } else if maxVal > 0.05 {
                return DisplayGammaBaseline(red: r, green: g, blue: b)
            }
        }

        // Clean linear identity fallback
        let ramp: [CGGammaValue] = (0..<Int(tableSize)).map { CGGammaValue($0) / CGGammaValue(tableSize - 1) }
        return DisplayGammaBaseline(red: ramp, green: ramp, blue: ramp)
    }

    static func currentMaxValue(for displayID: CGDirectDisplayID) -> CGGammaValue? {
        var r = [CGGammaValue](repeating: 0, count: Int(tableSize))
        var g = [CGGammaValue](repeating: 0, count: Int(tableSize))
        var b = [CGGammaValue](repeating: 0, count: Int(tableSize))
        var sampleCount: UInt32 = 0

        let err = CGGetDisplayTransferByTable(displayID, tableSize, &r, &g, &b, &sampleCount)
        guard err == .success && sampleCount == tableSize else { return nil }
        return max(r.max() ?? 0, g.max() ?? 0, b.max() ?? 0)
    }

    func apply(to displayID: CGDirectDisplayID, factor: Float) {
        let clampedFactor = max(1.0, factor)
        var r = red.map { $0 * clampedFactor }
        var g = green.map { $0 * clampedFactor }
        var b = blue.map { $0 * clampedFactor }
        CGSetDisplayTransferByTable(displayID, Self.tableSize, &r, &g, &b)
    }

    func restore(to displayID: CGDirectDisplayID) {
        var r = red
        var g = green
        var b = blue
        CGSetDisplayTransferByTable(displayID, Self.tableSize, &r, &g, &b)
    }
}

/// Manages optional XDR brightness boost (750–1600 nits) on EDR-capable displays using
/// a 1×1 corner Metal EDR trigger + 256-entry post-compositor Gamma transfer table scaling.
@MainActor
final class XDRBoostController: ObservableObject {
    static let shared = XDRBoostController()

    @Published private(set) var isEnabled: Bool = false
    @Published private(set) var isPausedForLowPower: Bool = false
    @Published private(set) var hasXDRDisplay: Bool = false
    @Published private(set) var liveHeadroom: Double = 1.0
    @Published private(set) var potentialHeadroom: Double = 1.0

    @Published var boostMultiplier: Double {
        didSet {
            UserDefaults.standard.set(boostMultiplier, forKey: Keys.boostMultiplier)
            if isEnabled {
                updateBoostedDisplays(forceGammaApply: true)
            }
        }
    }

    @Published var autoMaxSDRBrightness: Bool {
        didSet { UserDefaults.standard.set(autoMaxSDRBrightness, forKey: Keys.autoMaxSDRBrightness) }
    }

    @Published var pauseOnLowPower: Bool {
        didSet {
            UserDefaults.standard.set(pauseOnLowPower, forKey: Keys.pauseOnLowPower)
            evaluatePowerState()
        }
    }

    var targetNitsEstimate: Int {
        min(1600, Int((500.0 * boostMultiplier).rounded()))
    }

    private enum Keys {
        static let boostMultiplier = "DisplayLite.xdr.boostMultiplier"
        static let autoMaxSDRBrightness = "DisplayLite.xdr.autoMaxSDRBrightness"
        static let pauseOnLowPower = "DisplayLite.xdr.pauseOnLowPower"
    }

    private var triggers: [CGDirectDisplayID: MetalEDRTrigger] = [:]
    private var baselineTables: [CGDirectDisplayID: DisplayGammaBaseline] = [:]
    private var appliedGammaFactors: [CGDirectDisplayID: Float] = [:]
    private var savedSDRBrightness: [CGDirectDisplayID: Float] = [:]
    private var heartbeatTimer: Timer?
    private var rampTicksRemaining: Int = 0
    private var lutCheckCounter: Int = 0
    private var wasEnabledBeforeSleep = false
    private var observers: [NSObjectProtocol] = []

    private init() {
        let d = UserDefaults.standard
        let savedMult = d.double(forKey: Keys.boostMultiplier)
        self.boostMultiplier = savedMult >= 1.0 ? min(savedMult, 3.2) : 2.0 // Default ~1000 nit (2.0x)
        self.autoMaxSDRBrightness = d.object(forKey: Keys.autoMaxSDRBrightness) as? Bool ?? true
        self.pauseOnLowPower = d.object(forKey: Keys.pauseOnLowPower) as? Bool ?? true

        installObservers()
        refreshCapability()
    }

    func supportsXDR(displayID: CGDirectDisplayID) -> Bool {
        guard let screen = NSScreen.screens.first(where: {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        }) else { return false }
        return screen.maximumPotentialExtendedDynamicRangeColorComponentValue > 1.0
    }

    func refreshCapability() {
        let xdrScreens = findXDRScreens()
        hasXDRDisplay = !xdrScreens.isEmpty
        if let primary = xdrScreens.first(where: { CGDisplayIsBuiltin($0.1) != 0 }) ?? xdrScreens.first {
            liveHeadroom = Double(primary.0.maximumExtendedDynamicRangeColorComponentValue)
            potentialHeadroom = Double(primary.0.maximumPotentialExtendedDynamicRangeColorComponentValue)
        } else {
            liveHeadroom = 1.0
            potentialHeadroom = 1.0
        }
    }

    func toggle() {
        if isEnabled {
            disable()
        } else {
            enable()
        }
    }

    func enable() {
        guard !isEnabled else { return }

        let screens = findXDRScreens()
        guard !screens.isEmpty else {
            DisplayManager.shared.showBanner("Aktif XDR/HDR destekli ekran bulunamadı.")
            return
        }

        if pauseOnLowPower && ProcessInfo.processInfo.isLowPowerModeEnabled {
            isPausedForLowPower = true
            DisplayManager.shared.showBanner("XDR Boost, Düşük Güç Modu nedeniyle duraklatıldı.")
            return
        }

        isPausedForLowPower = false

        for (screen, displayID) in screens {
            if autoMaxSDRBrightness && CGDisplayIsBuiltin(displayID) != 0 {
                var cur: Float = 0.75
                if PrivateAPIs.getBrightness?(displayID, &cur) == 0 {
                    savedSDRBrightness[displayID] = cur
                }
                _ = PrivateAPIs.setBrightness?(displayID, 1.0)
            }

            if baselineTables[displayID] == nil {
                baselineTables[displayID] = DisplayGammaBaseline.captureClean(for: displayID)
            }

            let requestedEDR = desiredTriggerEDRValue(for: screen)
            if let trigger = MetalEDRTrigger(screen: screen, displayID: displayID, edrValue: requestedEDR) {
                triggers[displayID] = trigger
            }

            applyGammaIfReady(for: screen, displayID: displayID, force: false)
        }

        isEnabled = true
        lutCheckCounter = 0
        refreshCapability()
        startRampAndHeartbeat()
    }

    func disable() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        rampTicksRemaining = 0

        // Restore each boosted XDR display's original 256-entry LUT without touching external monitors
        for (displayID, baseline) in baselineTables {
            baseline.restore(to: displayID)
        }
        baselineTables.removeAll()
        appliedGammaFactors.removeAll()

        for trigger in triggers.values {
            trigger.tearDown()
        }
        triggers.removeAll()

        // Restore previous built-in SDR brightness without touching external monitors' Gamma LUTs
        for (displayID, prev) in savedSDRBrightness {
            _ = PrivateAPIs.setBrightness?(displayID, prev)
        }
        savedSDRBrightness.removeAll()

        isEnabled = false
        isPausedForLowPower = false
        refreshCapability()
    }

    func tearDownForQuit() {
        if isEnabled || !triggers.isEmpty || !baselineTables.isEmpty || !savedSDRBrightness.isEmpty {
            disable()
        }
    }

    // MARK: - Scheduling & Heartbeat

    private func startRampAndHeartbeat() {
        // Fast initial poll (150ms for ~2.1s) so gamma tracks macOS's smooth EDR headroom ramp-up
        // without highlight clipping, then transitions automatically to a lightweight 500ms steady timer.
        rampTicksRemaining = 14
        scheduleTimer(interval: 0.15)
    }

    private func scheduleTimer(interval: TimeInterval) {
        heartbeatTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.heartbeatTick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        heartbeatTimer = timer
    }

    private func heartbeatTick() {
        guard isEnabled else { return }

        if pauseOnLowPower && ProcessInfo.processInfo.isLowPowerModeEnabled {
            disable()
            isPausedForLowPower = true
            return
        }

        let screens = findXDRScreens()
        if screens.isEmpty {
            disable()
            return
        }

        let activeIDs = Set(screens.map { $0.1 })
        for id in Array(triggers.keys) where !activeIDs.contains(id) {
            tearDownDisplay(id)
        }

        lutCheckCounter += 1
        let shouldVerifyExternalLUTReset = (lutCheckCounter % 3 == 0)

        for (screen, displayID) in screens {
            if baselineTables[displayID] == nil {
                baselineTables[displayID] = DisplayGammaBaseline.captureClean(for: displayID)
            }

            let requestedEDR = desiredTriggerEDRValue(for: screen)
            if let trigger = triggers[displayID] {
                trigger.update(screen: screen, edrValue: requestedEDR, forceOrderFront: false)
            } else if let trigger = MetalEDRTrigger(screen: screen, displayID: displayID, edrValue: requestedEDR) {
                triggers[displayID] = trigger
            }

            // Detect if macOS (e.g. Night Shift or ColorSync) externally reset the display LUT
            var forceReapply = false
            if shouldVerifyExternalLUTReset,
               let expected = appliedGammaFactors[displayID],
               expected > 1.03,
               let currentMax = DisplayGammaBaseline.currentMaxValue(for: displayID),
               currentMax <= 1.02 {
                baselineTables[displayID] = DisplayGammaBaseline.captureClean(for: displayID)
                forceReapply = true
            }

            applyGammaIfReady(for: screen, displayID: displayID, force: forceReapply)
        }

        refreshCapability()

        if rampTicksRemaining > 0 {
            rampTicksRemaining -= 1
            if rampTicksRemaining == 0 {
                scheduleTimer(interval: 0.50)
            }
        }
    }

    private func updateBoostedDisplays(forceGammaApply: Bool = false, forceOrderFront: Bool = false) {
        let screens = findXDRScreens()
        for (screen, displayID) in screens {
            let requestedEDR = desiredTriggerEDRValue(for: screen)
            triggers[displayID]?.update(screen: screen, edrValue: requestedEDR, forceOrderFront: forceOrderFront)
            applyGammaIfReady(for: screen, displayID: displayID, force: forceGammaApply)
        }
        refreshCapability()
    }

    private func tearDownDisplay(_ displayID: CGDirectDisplayID) {
        if let baseline = baselineTables.removeValue(forKey: displayID) {
            baseline.restore(to: displayID)
        }
        appliedGammaFactors.removeValue(forKey: displayID)
        triggers.removeValue(forKey: displayID)?.tearDown()
    }

    // MARK: - EDR & Gamma Math

    private func desiredTriggerEDRValue(for screen: NSScreen) -> Double {
        let potential = Double(screen.maximumPotentialExtendedDynamicRangeColorComponentValue)
        return max(1.05, min(max(boostMultiplier, 1.05), max(potential, 1.05)))
    }

    private func applyGammaIfReady(for screen: NSScreen, displayID: CGDirectDisplayID, force: Bool) {
        guard let baseline = baselineTables[displayID] else { return }

        let currentHeadroom = Double(screen.maximumExtendedDynamicRangeColorComponentValue)
        let requestedLinear = max(1.0, boostMultiplier)

        // Clamp the linear luminance multiplier to currently granted EDR headroom so whites never clip
        // during the initial headroom ramp or thermal throttling.
        let effectiveLinear: Double
        if currentHeadroom > 1.02 {
            effectiveLinear = min(requestedLinear, currentHeadroom)
        } else {
            effectiveLinear = 1.0
        }

        // CoreGraphics display transfer tables operate in display-encoded (~2.2 gamma) space:
        // L_out / L_in = factor^2.2  =>  factor = effectiveLinear^(1 / 2.2)
        // 1.5x (750 nit) -> 1.20x | 2.0x (1000 nit) -> 1.37x | 3.2x (1600 nit) -> 1.70x
        let targetFactor: Float = effectiveLinear > 1.005
            ? Float(pow(effectiveLinear, 1.0 / 2.2))
            : 1.0

        if !force, let last = appliedGammaFactors[displayID], abs(last - targetFactor) < 0.002 {
            return
        }

        if targetFactor <= 1.002 {
            baseline.restore(to: displayID)
            appliedGammaFactors[displayID] = 1.0
        } else {
            baseline.apply(to: displayID, factor: targetFactor)
            appliedGammaFactors[displayID] = targetFactor
        }
    }

    private func findXDRScreens() -> [(NSScreen, CGDirectDisplayID)] {
        NSScreen.screens.compactMap { screen in
            guard screen.maximumPotentialExtendedDynamicRangeColorComponentValue > 1.0,
                  let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return nil
            }
            return (screen, num.uint32Value)
        }
    }

    // MARK: - System Observers

    private func installObservers() {
        let nc = NotificationCenter.default
        let wnc = NSWorkspace.shared.notificationCenter

        observers.append(
            nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    if self.isEnabled {
                        self.heartbeatTick()
                    } else {
                        self.refreshCapability()
                    }
                }
            }
        )

        observers.append(
            wnc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.isEnabled else { return }
                    // Ensure the 1×1 EDR trigger stays visible on the newly active Space
                    self.updateBoostedDisplays(forceGammaApply: false, forceOrderFront: true)
                }
            }
        )

        observers.append(
            nc.addObserver(forName: NSNotification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.evaluatePowerState()
                }
            }
        )

        observers.append(
            wnc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.wasEnabledBeforeSleep = self.isEnabled
                    if self.isEnabled {
                        self.disable()
                    }
                }
            }
        )

        observers.append(
            wnc.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    if self.isEnabled {
                        self.wasEnabledBeforeSleep = true
                        self.disable()
                    }
                }
            }
        )

        observers.append(
            wnc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.restoreAfterWakeIfNeeded()
                }
            }
        )

        observers.append(
            wnc.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.restoreAfterWakeIfNeeded()
                }
            }
        )
    }

    private func restoreAfterWakeIfNeeded() {
        guard wasEnabledBeforeSleep else { return }
        wasEnabledBeforeSleep = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            Task { @MainActor in
                guard let self, !self.isEnabled else { return }
                self.enable()
            }
        }
    }

    private func evaluatePowerState() {
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        if pauseOnLowPower && lowPower && isEnabled {
            disable()
            isPausedForLowPower = true
        } else if (!lowPower || !pauseOnLowPower) && isPausedForLowPower {
            isPausedForLowPower = false
            enable()
        }
    }
}
