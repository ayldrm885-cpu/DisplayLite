import SwiftUI
import CoreGraphics

private struct CardsHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 540
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

struct PopoverView: View {
    @ObservedObject var manager: DisplayManager
    @ObservedObject var settings: AppSettings
    @ObservedObject private var brightnessKeys = BrightnessKeyInterceptor.shared

    let onOpenSettings: () -> Void
    let onQuit: () -> Void
    let onPreferredHeightChange: (CGFloat) -> Void

    @State private var expandedIDs: Set<CGDirectDisplayID> = []
    @State private var didInitializeExpanded = false
    @State private var measuredCardsHeight: CGFloat = 540

    private var hasDisabledDisplay: Bool {
        manager.displays.contains { !$0.isEnabled }
    }

    private var showAccessibilityPromptBanner: Bool {
        settings.interceptBrightnessKeys &&
        !brightnessKeys.hasAccessibilityPermission &&
        !settings.didDismissAccessibilityBanner
    }

    var body: some View {
        ZStack {
            VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // One-click Accessibility Permission Banner for new users
                if showAccessibilityPromptBanner {
                    HStack(spacing: 8) {
                        Image(systemName: "keyboard.badge.ellipsis")
                            .font(.system(size: 13))
                            .foregroundColor(.accentColor)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(L10n.tr("F1/F2 Parlaklık Tuşları", en: "F1/F2 Brightness Keys"))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(.white)
                            Text(L10n.tr("İmleçteki ekranı kontrol için Erişilebilirlik izni ver.", en: "Grant Accessibility access to control cursor display."))
                                .font(.system(size: 10.5))
                                .foregroundColor(.white.opacity(0.72))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        Button(L10n.tr("İzin Ver", en: "Grant")) {
                            brightnessKeys.requestAccessibilityPermission()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)

                        Button {
                            settings.didDismissAccessibilityBanner = true
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundColor(.white.opacity(0.55))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color.accentColor.opacity(0.16))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.38), lineWidth: 0.75)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(.horizontal, 10)
                    .padding(.top, 10)
                }

                // Safety / Info Banner
                if let banner = manager.statusBanner {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundColor(.orange)
                        Text(banner)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(.white.opacity(0.92))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color.orange.opacity(0.18))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.orange.opacity(0.35), lineWidth: 0.75)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(.horizontal, 10)
                    .padding(.top, 10)
                }

                // Displays List — fills popover height cleanly without clipping
                ScrollView(.vertical, showsIndicators: measuredCardsHeight > 660) {
                    VStack(spacing: 10) {
                        if manager.displays.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "display.trianglebadge.exclamationmark")
                                    .font(.system(size: 24))
                                    .foregroundColor(.white.opacity(0.5))
                                Text(L10n.tr("Ekran algılanamadı", en: "No displays detected"))
                                    .font(.system(size: 12))
                                    .foregroundColor(.white.opacity(0.6))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 32)
                        } else {
                            ForEach(manager.displays) { display in
                                DisplayCardView(
                                    display: display,
                                    allDisplays: manager.displays,
                                    manager: manager,
                                    settings: settings,
                                    isExpanded: Binding(
                                        get: { expandedIDs.contains(display.id) },
                                        set: { shouldExpand in
                                            if shouldExpand {
                                                expandedIDs.insert(display.id)
                                            } else {
                                                expandedIDs.remove(display.id)
                                            }
                                        }
                                    )
                                )
                            }
                        }
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity)
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(key: CardsHeightPreferenceKey.self, value: geo.size.height)
                        }
                    )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onPreferenceChange(CardsHeightPreferenceKey.self) { height in
                    guard height > 40 else { return }
                    measuredCardsHeight = height
                    updatePopoverHeight(cardsHeight: height)
                }

                Divider().background(Color.white.opacity(0.12))

                // Bottom Footer Bar
                HStack(spacing: 8) {
                    if hasDisabledDisplay {
                        Button {
                            manager.restoreAllDisplays()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.uturn.backward.circle.fill")
                                    .font(.system(size: 11.5))
                                Text(L10n.tr("Tüm Ekranları Aç", en: "Restore All Displays"))
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.accentColor.opacity(0.88))
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    } else {
                        HStack(spacing: 6) {
                            Image(systemName: "display.2")
                                .font(.system(size: 11))
                                .foregroundColor(.white.opacity(0.6))
                            Text("DisplayLite")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(.white.opacity(0.75))
                        }
                    }

                    Spacer()

                    FooterIconButton(icon: "arrow.clockwise", tooltip: L10n.tr("Ekranları Yenile", en: "Refresh Displays")) {
                        manager.refreshDisplays(probeDDC: true)
                    }

                    FooterIconButton(icon: "gearshape.fill", tooltip: L10n.tr("Ayarlar", en: "Settings")) {
                        onOpenSettings()
                    }

                    Menu {
                        Button(L10n.tr("Ayarlar...", en: "Settings...")) {
                            onOpenSettings()
                        }
                        Button(L10n.tr("Tüm Ekranları Geri Aç (⌃⌥⌘R)", en: "Restore All Displays (⌃⌥⌘R)")) {
                            manager.restoreAllDisplays()
                        }
                        Button(L10n.tr("Harici Parlaklık Kalibrasyonunu Sıfırla", en: "Reset External Brightness Calibration")) {
                            GammaController.shared.restoreAll()
                            for d in manager.displays where !d.isBuiltin {
                                AppSettings.shared.saveGammaBrightness(1.0, for: d.id)
                            }
                            manager.refreshDisplays(probeDDC: false)
                        }
                        Divider()
                        Button(L10n.tr("DisplayLite'tan Çık", en: "Quit DisplayLite")) {
                            onQuit()
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 14))
                            .foregroundColor(.white.opacity(0.75))
                            .frame(width: 24, height: 24)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 24, height: 24)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.black.opacity(0.24))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(.dark)
        .onAppear {
            syncDefaultExpansion()
            updatePopoverHeight(cardsHeight: measuredCardsHeight)
        }
        .onChange(of: manager.displays) { _ in
            syncDefaultExpansion()
        }
        .onChange(of: manager.statusBanner) { _ in
            updatePopoverHeight(cardsHeight: measuredCardsHeight)
        }
    }

    private func updatePopoverHeight(cardsHeight: CGFloat) {
        let bannerExtra: CGFloat = (manager.statusBanner != nil ? 48 : 0) + (showAccessibilityPromptBanner ? 58 : 0)
        let footerHeight: CGFloat = 46
        let total = cardsHeight + bannerExtra + footerHeight
        let clamped = min(max(total, 360), 700)
        onPreferredHeightChange(clamped)
    }

    private func syncDefaultExpansion() {
        let enabledDisplays = manager.displays.filter { $0.isEnabled }
        if !didInitializeExpanded, let first = enabledDisplays.first {
            expandedIDs = [first.id]
            didInitializeExpanded = true
            return
        }
        let enabledIDs = Set(enabledDisplays.map { $0.id })
        if expandedIDs.intersection(enabledIDs).isEmpty, let firstEnabled = enabledDisplays.first {
            expandedIDs.insert(firstEnabled.id)
        }
    }
}

private struct FooterIconButton: View {
    let icon: String
    let tooltip: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(.white.opacity(isHovered ? 0.98 : 0.72))
                .frame(width: 24, height: 24)
                .background(
                    Circle()
                        .fill(isHovered ? Color.white.opacity(0.14) : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .help(tooltip)
        .onHover { isHovered = $0 }
    }
}
