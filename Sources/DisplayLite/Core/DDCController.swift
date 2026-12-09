import Foundation
import CoreGraphics
import IOKit

/// Handles Apple Silicon hardware DDC/CI communication via IOAVService (DCPAVServiceProxy).
/// Automatically supports both standard DP/USB-C (chip 0x37) and M1 Pro/Max built-in HDMI bridge (chip 0xB7).
final class DDCController {
    static let shared = DDCController()

    private let ddcDataAddress: UInt32 = 0x51
    private let candidateChipAddresses: [UInt32] = [0x37, 0xB7]

    enum VCPCode: UInt8 {
        case brightness = 0x10
        case contrast   = 0x12
        case volume     = 0x62
    }

    struct VCPValue {
        let current: Int
        let max: Int
        var normalized: Double {
            guard max > 0 else { return 0 }
            return Swift.min(1.0, Swift.max(0.0, Double(current) / Double(max)))
        }
    }

    private struct AVServiceHandle {
        let serviceRef: UnsafeMutableRawPointer
        let productName: String?
        var chipAddress: UInt32
    }

    private struct WriteKey: Hashable {
        let displayID: CGDirectDisplayID
        let code: VCPCode
    }

    private var cachedServices: [CGDirectDisplayID: AVServiceHandle] = [:]
    private var ddcSupportedCache: [CGDirectDisplayID: Bool] = [:]
    private var pendingWrites: [WriteKey: (displayName: String, value: UInt16)] = [:]
    private var isDrainingWrites = false
    private let queue = DispatchQueue(label: "com.displaylite.ddc", qos: .userInitiated)

    private init() {}

    func invalidateCache() {
        queue.sync {
            for (_, handle) in cachedServices {
                Unmanaged<AnyObject>.fromOpaque(handle.serviceRef).release()
            }
            cachedServices.removeAll()
            ddcSupportedCache.removeAll()
            pendingWrites.removeAll()
        }
    }

    /// Probes whether an external display responds to hardware DDC/CI (testing 0x37 then 0xB7 for M1 Pro/Max HDMI).
    func probeDDC(for displayID: CGDirectDisplayID, displayName: String) -> (supported: Bool, brightness: VCPValue?) {
        guard CGDisplayIsBuiltin(displayID) == 0 else { return (false, nil) }
        return queue.sync {
            guard var handle = resolveAVServiceHandle(for: displayID, displayName: displayName) else {
                ddcSupportedCache[displayID] = false
                return (false, nil)
            }

            for chip in candidateChipAddresses {
                if let val = readVCPInternal(av: handle.serviceRef, chipAddress: chip, code: .brightness) {
                    handle.chipAddress = chip
                    cachedServices[displayID] = handle
                    ddcSupportedCache[displayID] = true
                    HardwareDisplayProbe.log("DDC/CI probe SUCCESS for \(displayName) (id=\(displayID)) chip=0x\(String(chip, radix: 16)) brightness=\(val.current)/\(val.max)")
                    return (true, val)
                }
            }

            ddcSupportedCache[displayID] = false
            HardwareDisplayProbe.log("DDC/CI probe unsupported for \(displayName) (id=\(displayID)); falling back to Gamma LUT.")
            return (false, nil)
        }
    }

    func isDDCSupported(for displayID: CGDirectDisplayID) -> Bool {
        queue.sync { ddcSupportedCache[displayID] ?? false }
    }

    func readVCP(for displayID: CGDirectDisplayID, displayName: String, code: VCPCode) -> VCPValue? {
        queue.sync {
            guard let handle = resolveAVServiceHandle(for: displayID, displayName: displayName) else { return nil }
            return readVCPInternal(av: handle.serviceRef, chipAddress: handle.chipAddress, code: code)
        }
    }

    /// Coalesced async hardware DDC write so dragging sliders or rapid F1/F2 presses never lag the I2C bus.
    func writeVCPAsync(for displayID: CGDirectDisplayID, displayName: String, code: VCPCode, value: Int) {
        let clamped = UInt16(Swift.max(0, Swift.min(100, value)))
        queue.async { [weak self] in
            guard let self else { return }
            self.pendingWrites[WriteKey(displayID: displayID, code: code)] = (displayName, clamped)
            guard !self.isDrainingWrites else { return }
            self.isDrainingWrites = true
            self.drainWrites()
        }
    }

    private func drainWrites() {
        while !pendingWrites.isEmpty {
            let batch = pendingWrites
            pendingWrites.removeAll()
            for (key, payload) in batch {
                if let handle = resolveAVServiceHandle(for: key.displayID, displayName: payload.displayName) {
                    writeVCPInternal(av: handle.serviceRef, chipAddress: handle.chipAddress, code: key.code, value: payload.value)
                }
            }
        }
        isDrainingWrites = false
    }

    // MARK: - Private I2C Helpers

    private func resolveAVServiceHandle(for displayID: CGDirectDisplayID, displayName: String) -> AVServiceHandle? {
        if let existing = cachedServices[displayID] {
            return existing
        }
        guard let createFn = PrivateAPIs.avServiceCreateWithService else { return nil }

        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        var candidates: [(io_service_t, String?)] = []
        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { break }

            let location = IORegistryEntryCreateCFProperty(service, "Location" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
            if location == "External" {
                let prodName = extractAncestorProductName(for: service)
                candidates.append((service, prodName))
            } else {
                IOObjectRelease(service)
            }
        }

        let chosen: (io_service_t, String?)?
        if let exact = candidates.first(where: { $0.1?.localizedCaseInsensitiveContains(displayName) == true || displayName.localizedCaseInsensitiveContains($0.1 ?? "___") }) {
            chosen = exact
        } else {
            chosen = candidates.first
        }

        var resultHandle: AVServiceHandle?
        for (svc, prodName) in candidates {
            if svc == chosen?.0, let av = createFn(kCFAllocatorDefault, svc) {
                let handle = AVServiceHandle(serviceRef: av, productName: prodName, chipAddress: 0x37)
                cachedServices[displayID] = handle
                resultHandle = handle
            }
            IOObjectRelease(svc)
        }
        return resultHandle
    }

    private func extractAncestorProductName(for service: io_registry_entry_t) -> String? {
        var current = service
        var depth = 0
        while depth < 6 {
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent) == KERN_SUCCESS else { break }
            if current != service { IOObjectRelease(current) }
            current = parent
            depth += 1

            if let attrs = IORegistryEntryCreateCFProperty(current, "DisplayAttributes" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
               let productAttrs = attrs["ProductAttributes"] as? [String: Any],
               let name = productAttrs["ProductName"] as? String {
                IOObjectRelease(current)
                return name
            }
        }
        if current != service { IOObjectRelease(current) }
        return nil
    }

    private func readVCPInternal(av: UnsafeMutableRawPointer, chipAddress: UInt32, code: VCPCode) -> VCPValue? {
        guard let writeFn = PrivateAPIs.avServiceWriteI2C,
              let readFn = PrivateAPIs.avServiceReadI2C else { return nil }

        // DDC/CI destination byte is always 0x6E (7-bit 0x37 << 1), even when chipAddress uses 0xB7 (0x37 | 0x80)
        let checksum: UInt8 = 0x6E ^ 0x51 ^ 0x82 ^ 0x01 ^ code.rawValue
        var writePacket: [UInt8] = [0x82, 0x01, code.rawValue, checksum]

        for _ in 0..<2 {
            let wRes = writePacket.withUnsafeMutableBytes { ptr in
                writeFn(av, chipAddress, ddcDataAddress, ptr.baseAddress!, UInt32(ptr.count))
            }
            guard wRes == KERN_SUCCESS else { continue }
            usleep(45_000)

            var readBuf = [UInt8](repeating: 0, count: 12)
            let rRes = readBuf.withUnsafeMutableBytes { ptr in
                readFn(av, chipAddress, 0x00, ptr.baseAddress!, UInt32(ptr.count))
            }
            guard rRes == KERN_SUCCESS else { continue }

            // Validate DDC/CI VCP Feature Reply: [0x6E, 0x88, 0x02, 0x00, VCP, type, maxH, maxL, curH, curL, chk]
            if readBuf[0] == 0x6E, readBuf[2] == 0x02, readBuf[3] == 0x00, readBuf[4] == code.rawValue {
                let maxVal = (Int(readBuf[6]) << 8) | Int(readBuf[7])
                let curVal = (Int(readBuf[8]) << 8) | Int(readBuf[9])
                if maxVal > 0 && curVal <= maxVal {
                    return VCPValue(current: curVal, max: maxVal)
                }
            }
        }
        return nil
    }

    private func writeVCPInternal(av: UnsafeMutableRawPointer, chipAddress: UInt32, code: VCPCode, value: UInt16) {
        guard let writeFn = PrivateAPIs.avServiceWriteI2C else { return }
        let hi = UInt8((value >> 8) & 0xFF)
        let lo = UInt8(value & 0xFF)
        let checksum: UInt8 = 0x6E ^ 0x51 ^ 0x84 ^ 0x03 ^ code.rawValue ^ hi ^ lo
        var packet: [UInt8] = [0x84, 0x03, code.rawValue, hi, lo, checksum]

        for _ in 0..<2 {
            _ = packet.withUnsafeMutableBytes { ptr in
                writeFn(av, chipAddress, ddcDataAddress, ptr.baseAddress!, UInt32(ptr.count))
            }
            usleep(12_000)
        }
    }
}
