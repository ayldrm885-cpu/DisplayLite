import Foundation
import CoreGraphics
import IOKit
import ObjectiveC.runtime

/// Safe dynamic wrappers around macOS private display frameworks (SkyLight, DisplayServices, MonitorPanel, IOKit IOAVService).
enum PrivateAPIs {

    // MARK: - SkyLight / CoreGraphics
    typealias CGSConfigureDisplayEnabledFn = @convention(c) (CGDisplayConfigRef?, CGDirectDisplayID, Bool) -> CGError

    private static let skyLightHandle: UnsafeMutableRawPointer? = {
        dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
            ?? dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY)
    }()

    static let configureDisplayEnabled: CGSConfigureDisplayEnabledFn? = {
        guard let h = skyLightHandle,
              let sym = dlsym(h, "CGSConfigureDisplayEnabled") else { return nil }
        return unsafeBitCast(sym, to: CGSConfigureDisplayEnabledFn.self)
    }()

    // MARK: - DisplayServices
    typealias DSGetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    typealias DSSetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32
    typealias DSGetAutoBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Bool>) -> Int32
    typealias DSSetAutoBrightnessFn = @convention(c) (CGDirectDisplayID, Bool) -> Int32

    private static let displayServicesHandle: UnsafeMutableRawPointer? = {
        dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    }()

    static let getBrightness: DSGetBrightnessFn? = {
        guard let h = displayServicesHandle,
              let sym = dlsym(h, "DisplayServicesGetBrightness") else { return nil }
        return unsafeBitCast(sym, to: DSGetBrightnessFn.self)
    }()

    static let getLinearBrightness: DSGetBrightnessFn? = {
        guard let h = displayServicesHandle,
              let sym = dlsym(h, "DisplayServicesGetLinearBrightness") else { return nil }
        return unsafeBitCast(sym, to: DSGetBrightnessFn.self)
    }()

    static let setBrightness: DSSetBrightnessFn? = {
        guard let h = displayServicesHandle,
              let sym = dlsym(h, "DisplayServicesSetBrightness") else { return nil }
        return unsafeBitCast(sym, to: DSSetBrightnessFn.self)
    }()

    static let getAutoBrightness: DSGetAutoBrightnessFn? = {
        guard let h = displayServicesHandle,
              let sym = dlsym(h, "DisplayServicesAmbientLightCompensationEnabled") else { return nil }
        return unsafeBitCast(sym, to: DSGetAutoBrightnessFn.self)
    }()

    static let setAutoBrightness: DSSetAutoBrightnessFn? = {
        guard let h = displayServicesHandle,
              let sym = dlsym(h, "DisplayServicesEnableAmbientLightCompensation") else { return nil }
        return unsafeBitCast(sym, to: DSSetAutoBrightnessFn.self)
    }()

    // MARK: - IOKit IOAVService (Apple Silicon DDC/CI)
    typealias IOAVServiceRef = UnsafeMutableRawPointer
    typealias IOAVServiceCreateWithServiceFn = @convention(c) (CFAllocator?, io_service_t) -> IOAVServiceRef?
    typealias IOAVServiceWriteI2CFn = @convention(c) (IOAVServiceRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
    typealias IOAVServiceReadI2CFn = @convention(c) (IOAVServiceRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn

    private static let ioKitHandle: UnsafeMutableRawPointer? = {
        dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY)
    }()

    static let avServiceCreateWithService: IOAVServiceCreateWithServiceFn? = {
        guard let h = ioKitHandle,
              let sym = dlsym(h, "IOAVServiceCreateWithService") else { return nil }
        return unsafeBitCast(sym, to: IOAVServiceCreateWithServiceFn.self)
    }()

    static let avServiceWriteI2C: IOAVServiceWriteI2CFn? = {
        guard let h = ioKitHandle,
              let sym = dlsym(h, "IOAVServiceWriteI2C") else { return nil }
        return unsafeBitCast(sym, to: IOAVServiceWriteI2CFn.self)
    }()

    static let avServiceReadI2C: IOAVServiceReadI2CFn? = {
        guard let h = ioKitHandle,
              let sym = dlsym(h, "IOAVServiceReadI2C") else { return nil }
        return unsafeBitCast(sym, to: IOAVServiceReadI2CFn.self)
    }()

    // MARK: - MonitorPanel (Rotation on Apple Silicon)
    private static let monitorPanelLoaded: Bool = {
        Bundle(path: "/System/Library/PrivateFrameworks/MonitorPanel.framework")?.load() ?? false
    }()

    private static func findMPDisplay(for displayID: CGDirectDisplayID) -> NSObject? {
        guard monitorPanelLoaded,
              let mgrClass = NSClassFromString("MPDisplayMgr") as? NSObject.Type else { return nil }
        let mgr = mgrClass.init()
        let displaysSel = NSSelectorFromString("displays")
        guard mgr.responds(to: displaysSel),
              let displays = mgr.perform(displaysSel)?.takeUnretainedValue() as? [NSObject] else {
            return nil
        }
        return displays.first { obj in
            if let num = obj.value(forKey: "displayID") as? NSNumber {
                return num.uint32Value == displayID
            }
            return false
        }
    }

    static func canRotateDisplay(_ displayID: CGDirectDisplayID) -> Bool {
        guard let mp = findMPDisplay(for: displayID) else { return false }
        let sel = NSSelectorFromString("canChangeOrientation")
        guard mp.responds(to: sel) else { return false }
        return (mp.value(forKey: "canChangeOrientation") as? Bool) ?? false
    }

    static func setDisplayRotation(_ displayID: CGDirectDisplayID, degrees: Int) -> Bool {
        guard [0, 90, 180, 270].contains(degrees),
              let mp = findMPDisplay(for: displayID) else { return false }
        let sel = NSSelectorFromString("setOrientation:")
        guard mp.responds(to: sel),
              let imp = class_getMethodImplementation(type(of: mp), sel) else { return false }
        typealias SetOrientationIMP = @convention(c) (AnyObject, Selector, Int32) -> Void
        let fn = unsafeBitCast(imp, to: SetOrientationIMP.self)
        fn(mp, sel, Int32(degrees))
        return true
    }
}
