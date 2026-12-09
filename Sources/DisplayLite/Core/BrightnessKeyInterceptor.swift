import Foundation
import AppKit
import CoreGraphics
import ApplicationServices

/// Intercepts physical macOS brightness keys (F1 / F2, plus fine-step Option+Shift) and routes them
/// to whichever display the mouse cursor is currently on, showing the BetterDisplay-style OSD.
final class BrightnessKeyInterceptor: ObservableObject {
    static let shared = BrightnessKeyInterceptor()

    @Published private(set) var hasAccessibilityPermission: Bool = AXIsProcessTrusted()
    @Published private(set) var isTapActive: Bool = false

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var permissionPollTimer: Timer?

    // NX_SYSDEFINED media key constants
    private static let nxSysDefinedType = CGEventType(rawValue: 14)!
    private static let nxKeyTypeBrightnessUp: Int = 2
    private static let nxKeyTypeBrightnessDown: Int = 3

    private init() {}

    func start() {
        stop()
        refreshPermissionStatus()

        guard AppSettings.shared.interceptBrightnessKeys else { return }

        if hasAccessibilityPermission {
            installEventTap()
        } else {
            startPermissionPolling()
        }
    }

    func stop() {
        permissionPollTimer?.invalidate()
        permissionPollTimer = nil

        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let src = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
            runLoopSource = nil
        }
        eventTap = nil
        DispatchQueue.main.async {
            self.isTapActive = false
        }
    }

    func refreshPermissionStatus() {
        let trusted = AXIsProcessTrusted()
        DispatchQueue.main.async {
            self.hasAccessibilityPermission = trusted
        }
    }

    func requestAccessibilityPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        DispatchQueue.main.async {
            self.hasAccessibilityPermission = trusted
        }
        if trusted {
            start()
        } else {
            startPermissionPolling()
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    private func startPermissionPolling() {
        permissionPollTimer?.invalidate()
        permissionPollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            let trusted = AXIsProcessTrusted()
            if trusted != self.hasAccessibilityPermission {
                DispatchQueue.main.async {
                    self.hasAccessibilityPermission = trusted
                }
            }
            if trusted && AppSettings.shared.interceptBrightnessKeys {
                self.permissionPollTimer?.invalidate()
                self.permissionPollTimer = nil
                self.installEventTap()
            }
        }
    }

    private func installEventTap() {
        let mask = CGEventMask(1 << Self.nxSysDefinedType.rawValue)

        let callback: CGEventTapCallBack = { _, type, event, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = BrightnessKeyInterceptor.shared.eventTap {
                    CGEvent.tapEnable(tap: tap, enable: true)
                }
                return Unmanaged.passUnretained(event)
            }

            guard type == BrightnessKeyInterceptor.nxSysDefinedType,
                  AppSettings.shared.interceptBrightnessKeys,
                  let nsEvent = NSEvent(cgEvent: event),
                  nsEvent.subtype.rawValue == 8 else {
                return Unmanaged.passUnretained(event)
            }

            let data1 = nsEvent.data1
            let keyCode = (data1 & 0xFFFF0000) >> 16
            let keyFlags = data1 & 0x0000FFFF
            let keyState = (keyFlags & 0xFF00) >> 8

            guard keyCode == BrightnessKeyInterceptor.nxKeyTypeBrightnessUp ||
                  keyCode == BrightnessKeyInterceptor.nxKeyTypeBrightnessDown else {
                return Unmanaged.passUnretained(event)
            }

            // keyState 0x0A = key down, 0x0B = key up
            if keyState == 0x0A {
                let isFineStep = event.flags.contains(.maskAlternate) && event.flags.contains(.maskShift)
                let step = isFineStep ? (1.0 / 64.0) : (1.0 / 16.0)
                let delta = (keyCode == BrightnessKeyInterceptor.nxKeyTypeBrightnessUp) ? step : -step
                DispatchQueue.main.async {
                    DisplayManager.shared.stepBrightnessForCursorDisplay(delta: delta)
                }
            }

            // Consume both key-down and key-up so macOS doesn't double-adjust or show stock HUD
            return nil
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: nil
        ) else {
            HardwareDisplayProbe.log("BrightnessKeyInterceptor failed to create CGEventTap (Accessibility needed).")
            DispatchQueue.main.async {
                self.isTapActive = false
            }
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
        HardwareDisplayProbe.log("BrightnessKeyInterceptor CGEventTap active!")
        DispatchQueue.main.async {
            self.isTapActive = true
        }
    }
}
