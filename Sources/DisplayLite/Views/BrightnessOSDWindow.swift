import SwiftUI
import AppKit
import CoreGraphics

final class BrightnessOSDState: ObservableObject {
    @Published var displayName: String = ""
    @Published var brightness: Double = 0.5
    @Published var nits: Int = 250
}

/// Floating non-activating BetterDisplay-style Brightness OSD pill shown at the top-center of the target display.
final class BrightnessOSDController {
    static let shared = BrightnessOSDController()

    private let state = BrightnessOSDState()
    private var panel: NSPanel?
    private var hideWorkItem: DispatchWorkItem?

    private let panelSize = NSSize(width: 318, height: 74)

    private init() {}

    func show(displayID: CGDirectDisplayID, displayName: String, brightness: Double, nits: Int) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.state.displayName = displayName
            self.state.brightness = max(0.0, min(1.0, brightness))
            self.state.nits = max(0, nits)

            let panel = self.ensurePanel()
            self.position(panel: panel, on: displayID)

            self.hideWorkItem?.cancel()

            if !panel.isVisible {
                panel.alphaValue = 0.0
                panel.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.14
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    panel.animator().alphaValue = 1.0
                }
            } else if panel.alphaValue < 0.98 {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.10
                    panel.animator().alphaValue = 1.0
                }
            }

            let work = DispatchWorkItem { [weak self] in
                self?.fadeOut()
            }
            self.hideWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.45, execute: work)
        }
    }

    private func fadeOut() {
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.32
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().alphaValue = 0.0
        }, completionHandler: {
            if panel.alphaValue <= 0.02 {
                panel.orderOut(nil)
            }
        })
    }

    private func ensurePanel() -> NSPanel {
        if let existing = panel { return existing }

        let p = NSPanel(
            contentRect: NSRect(origin: .zero, size: panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.isReleasedWhenClosed = false

        let hosting = NSHostingView(rootView: BrightnessOSDView(state: state))
        hosting.frame = NSRect(origin: .zero, size: panelSize)
        p.contentView = hosting

        self.panel = p
        return p
    }

    private func position(panel: NSPanel, on displayID: CGDirectDisplayID) {
        let targetScreen = NSScreen.screens.first { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        } ?? NSScreen.main ?? NSScreen.screens.first

        guard let screen = targetScreen else { return }
        let visible = screen.visibleFrame
        let x = visible.midX - (panelSize.width / 2.0)
        // Top-center just beneath the menu bar (like BetterDisplay's top OSD)
        let y = visible.maxY - panelSize.height - 16.0
        panel.setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
    }
}

private struct BrightnessOSDView: View {
    @ObservedObject var state: BrightnessOSDState

    private let tickCount = 16

    var body: some View {
        ZStack {
            VisualEffectView(material: .hudWindow, blendingMode: .withinWindow)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(Color.black.opacity(0.28))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.9)
                )

            VStack(alignment: .leading, spacing: 10) {
                // Top Row: Monitor Name + Frosted Pill Badge ("88% • 325 nit")
                HStack(spacing: 10) {
                    Text(state.displayName)
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)

                    Text("\(Int((state.brightness * 100).rounded()))% • \(state.nits) nit")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundColor(Color.black.opacity(0.84))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(Color.white.opacity(0.86))
                        )

                    Spacer(minLength: 0)
                }

                // Bottom Row: Dim Sun + Smooth Progress Bar + 16 Tick Dots + Bright Sun
                HStack(spacing: 9) {
                    Image(systemName: "sun.min")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(.white.opacity(0.72))
                        .frame(width: 14)

                    VStack(spacing: 4.5) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.white.opacity(0.22))
                                    .frame(height: 5.5)

                                Capsule()
                                    .fill(Color.white.opacity(0.95))
                                    .frame(width: max(5.5, geo.size.width * CGFloat(state.brightness)), height: 5.5)
                                    .animation(.easeOut(duration: 0.08), value: state.brightness)
                            }
                        }
                        .frame(height: 5.5)

                        // 16 subtle tick dots underneath the bar
                        HStack(spacing: 0) {
                            ForEach(0..<tickCount, id: \.self) { idx in
                                let threshold = Double(idx + 1) / Double(tickCount)
                                Circle()
                                    .fill(Color.white.opacity(state.brightness >= threshold - 0.02 ? 0.58 : 0.25))
                                    .frame(width: 2.4, height: 2.4)
                                if idx < tickCount - 1 {
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                        .padding(.horizontal, 3)
                    }

                    Image(systemName: "sun.max.fill")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.white.opacity(0.92))
                        .frame(width: 15)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
        }
        .frame(width: 318, height: 74)
        .preferredColorScheme(.dark)
    }
}
