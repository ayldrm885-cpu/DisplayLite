import SwiftUI
import CoreGraphics

struct DisplayCardView: View {
    let display: DisplayItem
    let allDisplays: [DisplayItem]
    @ObservedObject var manager: DisplayManager
    @ObservedObject var settings: AppSettings
    @ObservedObject private var xdrBoost = XDRBoostController.shared
    @Binding var isExpanded: Bool

    @State private var localBrightness: Double
    @State private var isDraggingBrightness = false
    @State private var resolutionIndex: Double = 0
    @State private var isDraggingResolution = false

    init(
        display: DisplayItem,
        allDisplays: [DisplayItem],
        manager: DisplayManager,
        settings: AppSettings,
        isExpanded: Binding<Bool>
    ) {
        self.display = display
        self.allDisplays = allDisplays
        self.manager = manager
        self.settings = settings
        self._isExpanded = isExpanded
        self._localBrightness = State(initialValue: display.brightness)
    }

    private var canDisableThisDisplay: Bool {
        if !display.isEnabled { return true }
        let activeUnmirrored = allDisplays.filter { $0.isEnabled && !$0.isMirrored }
        return activeUnmirrored.count > 1
    }

    private var brightnessTitle: String {
        switch display.brightnessBackend {
        case .native: return L10n.tr("Parlaklık", en: "Brightness")
        case .ddc: return L10n.tr("Parlaklık (DDC)", en: "Brightness (DDC)")
        case .gamma: return L10n.tr("Parlaklık (Birleşik)", en: "Brightness (Combined)")
        case .combined: return L10n.tr("Parlaklık (Birleşik)", en: "Brightness (Combined)")
        }
    }

    private var currentResolutionIndex: Int {
        if let idx = display.resolutionOptions.firstIndex(where: {
            $0.width == display.currentWidth && $0.height == display.currentHeight && $0.isHiDPI == display.isHiDPI
        }) {
            return idx
        }
        return max(0, display.resolutionOptions.count - 1)
    }

    var body: some View {
        VStack(spacing: 10) {
            // MARK: - Header Pill with Switch
            HStack(spacing: 8) {
                Image(systemName: display.isBuiltin ? "laptopcomputer" : "display")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(display.isEnabled ? .white.opacity(0.92) : .white.opacity(0.4))
                    .frame(width: 18)

                Text(display.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(display.isEnabled ? .white : .white.opacity(0.5))
                    .lineLimit(1)

                if display.isMain && display.isEnabled {
                    Text("M")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.black.opacity(0.85))
                        .frame(width: 15, height: 15)
                        .background(Color.white.opacity(0.75))
                        .clipShape(Circle())
                        .help("Ana Ekran")
                }

                if !display.isEnabled {
                    Text(L10n.tr("Kapalı", en: "Off"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.orange.opacity(0.95))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.16))
                        .clipShape(Capsule())
                } else if display.isMirrored {
                    Text(L10n.tr("Yansıtılıyor", en: "Mirrored"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.cyan)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.cyan.opacity(0.16))
                        .clipShape(Capsule())
                }

                Spacer()

                Toggle("", isOn: Binding(
                    get: { display.isEnabled },
                    set: { newValue in
                        manager.setDisplayEnabled(display.id, enabled: newValue)
                    }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .disabled(display.isEnabled && !canDisableThisDisplay)
                .help(
                    display.isEnabled
                    ? (canDisableThisDisplay ? "Ekranı kapat (bağlantıyı kes)" : "Son açık ekran kapatılamaz")
                    : "Ekranı yeniden aç"
                )
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(display.isEnabled ? Color.white.opacity(0.09) : Color.white.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.white.opacity(display.isEnabled ? 0.14 : 0.06), lineWidth: 0.75)
                    )
            )

            // MARK: - Controls (Only when Enabled)
            if display.isEnabled {
                VStack(spacing: 9) {
                    // Brightness Slider
                    VStack(spacing: 4) {
                        HStack {
                            Text(brightnessTitle)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.white.opacity(0.72))
                            Spacer()
                            Text("\(Int((localBrightness * 100).rounded()))% • \(display.currentNits) nit")
                                .font(.system(size: 11, weight: .medium).monospacedDigit())
                                .foregroundColor(.white.opacity(0.85))
                        }
                        HStack(spacing: 8) {
                            Image(systemName: "sun.max.fill")
                                .font(.system(size: 11))
                                .foregroundColor(.white.opacity(0.75))
                                .frame(width: 14)

                            Slider(
                                value: $localBrightness,
                                in: 0.0...1.0,
                                onEditingChanged: { editing in
                                    isDraggingBrightness = editing
                                }
                            )
                            .controlSize(.small)
                            .tint(.white)
                            .onChange(of: localBrightness) { newVal in
                                if isDraggingBrightness || abs(newVal - display.brightness) > 0.015 {
                                    manager.setBrightness(newVal, for: display.id, showOSD: isDraggingBrightness)
                                }
                            }
                        }
                    }

                    // Resolution Slider
                    if settings.showResolutionSlider && display.resolutionOptions.count > 1 && !display.isMirrored {
                        VStack(spacing: 4) {
                            HStack {
                                Text(L10n.tr("Çözünürlük", en: "Resolution"))
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(.white.opacity(0.72))
                                Spacer()
                                let previewOpt = display.resolutionOptions[safe: Int(resolutionIndex.rounded())]
                                Text(isDraggingResolution ? (previewOpt?.label ?? display.resolutionText) : display.resolutionText)
                                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                                    .foregroundColor(.white.opacity(0.85))
                            }
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(.white.opacity(0.75))
                                    .frame(width: 14)

                                Slider(
                                    value: $resolutionIndex,
                                    in: 0...Double(max(1, display.resolutionOptions.count - 1)),
                                    step: 1,
                                    onEditingChanged: { editing in
                                        isDraggingResolution = editing
                                        if !editing {
                                            let idx = Int(resolutionIndex.rounded())
                                            if let opt = display.resolutionOptions[safe: idx] {
                                                manager.setResolution(opt, for: display.id)
                                            }
                                        }
                                    }
                                )
                                .controlSize(.small)
                                .tint(.white)
                            }
                        }
                    }

                    // MARK: - Expandable Advanced Section
                    if isExpanded && !settings.compactMenuMode {
                        Divider().background(Color.white.opacity(0.1))

                        VStack(spacing: 4) {
                            // Refresh Rate Menu
                            if settings.showRefreshRateRow && !display.refreshRateOptions.isEmpty && !display.isMirrored {
                                MenuRow(icon: "waveform.path.ecg", title: L10n.tr("Yenileme Hızı", en: "Refresh Rate"), value: display.refreshRateText) {
                                    ForEach(display.refreshRateOptions, id: \.self) { hz in
                                        Button {
                                            manager.setRefreshRate(hz, for: display.id)
                                        } label: {
                                            let isCur = abs(hz - display.currentRefreshRate) < 0.5
                                            Text(isCur ? "✓ \(formatHz(hz))" : formatHz(hz))
                                        }
                                    }
                                }
                            }

                            // Resolution Dropdown List
                            if !display.resolutionOptions.isEmpty && !display.isMirrored {
                                MenuRow(icon: "rectangle.arrowtriangle.2.outward", title: L10n.tr("Görüntüleme Modu", en: "Display Mode"), value: display.resolutionText) {
                                    ForEach(display.resolutionOptions.reversed()) { opt in
                                        Button {
                                            manager.setResolution(opt, for: display.id)
                                        } label: {
                                            let isCur = opt.width == display.currentWidth && opt.height == display.currentHeight && opt.isHiDPI == display.isHiDPI
                                            Text(isCur ? "✓ \(opt.detailLabel)" : opt.detailLabel)
                                        }
                                    }
                                }
                            }

                            // Mirroring Menu
                            if settings.showMirrorRow && allDisplays.filter({ $0.isEnabled }).count > 1 {
                                let mirrorLabel: String = {
                                    if display.isMirrored,
                                       let masterID = display.mirrorMasterID,
                                       let master = allDisplays.first(where: { $0.id == masterID }) {
                                        return master.name
                                    }
                                    return L10n.tr("Kapalı", en: "Off")
                                }()

                                MenuRow(icon: "rectangle.on.rectangle", title: L10n.tr("Ekran Yansıtma", en: "Mirroring"), value: mirrorLabel) {
                                    Button {
                                        manager.setMirroring(for: display.id, masterID: nil)
                                    } label: {
                                        let label = L10n.tr("Yansıtmayı Kapat (Genişlet)", en: "Stop Mirroring (Extend)")
                                        Text(!display.isMirrored ? "✓ \(label)" : label)
                                    }
                                    Divider()
                                    ForEach(allDisplays.filter { $0.id != display.id && $0.isEnabled && !$0.isMirrored }) { other in
                                        Button {
                                            manager.setMirroring(for: display.id, masterID: other.id)
                                        } label: {
                                            let isTarget = display.mirrorMasterID == other.id
                                            let label = L10n.tr("\(other.name) Ekranını Yansıt", en: "Mirror \(other.name)")
                                            Text(isTarget ? "✓ \(label)" : label)
                                        }
                                    }
                                }
                            }

                            // Rotation Menu
                            if settings.showRotationRow && display.canRotate && !display.isMirrored {
                                MenuRow(icon: "rotate.right", title: L10n.tr("Ekranı Döndür", en: "Rotation"), value: rotationLabel(display.rotation)) {
                                    ForEach([0, 90, 180, 270], id: \.self) { deg in
                                        Button {
                                            manager.setRotation(deg, for: display.id)
                                        } label: {
                                            Text(display.rotation == deg ? "✓ \(rotationLabel(deg))" : rotationLabel(deg))
                                        }
                                    }
                                }
                            }
                        }

                        // Quick Action Pills (BetterDisplay-style circular icon toggles)
                        if settings.showQuickActions && !display.isMirrored {
                            VStack(spacing: 3) {
                                QuickToggleRow(
                                    icon: "sparkles",
                                    title: L10n.tr("Yüksek Çözünürlük (HiDPI)", en: "High Resolution (HiDPI)"),
                                    isActive: display.isHiDPI
                                ) {
                                    manager.setHiDPI(!display.isHiDPI, for: display.id)
                                }

                                if settings.showNotchToggle && display.supportsNotchToggle {
                                    QuickToggleRow(
                                        icon: "menubar.rectangle",
                                        title: L10n.tr("Ekran Çentiği", en: "Display Notch"),
                                        isActive: display.isNotchEnabled
                                    ) {
                                        manager.setNotchEnabled(!display.isNotchEnabled, for: display.id)
                                    }
                                }

                                if allDisplays.filter({ $0.isEnabled && !$0.isMirrored }).count > 1 {
                                    QuickToggleRow(
                                        icon: "m.circle.fill",
                                        title: display.isMain
                                            ? L10n.tr("Ana Ekran", en: "Main Display")
                                            : L10n.tr("Ana Ekran Olarak Belirle", en: "Set as Main Display"),
                                        isActive: display.isMain
                                    ) {
                                        if !display.isMain {
                                            manager.setMainDisplay(display.id)
                                        }
                                    }
                                }

                                if display.supportsAutoBrightness {
                                    QuickToggleRow(
                                        icon: "a.circle.fill",
                                        title: L10n.tr("Otomatik Parlaklık", en: "Auto Brightness"),
                                        isActive: display.autoBrightnessEnabled
                                    ) {
                                        manager.setAutoBrightness(!display.autoBrightnessEnabled, for: display.id)
                                    }
                                }

                                // XDR 1600 Nit Boost (Metal Overlay) — only on XDR-capable built-in display
                                if display.isBuiltin && xdrBoost.supportsXDR(displayID: display.id) {
                                    QuickToggleRow(
                                        icon: "bolt.fill",
                                        title: xdrBoost.isEnabled
                                            ? L10n.tr("XDR Boost Aktif (~\(xdrBoost.targetNitsEstimate) nit)", en: "XDR Boost Active (~\(xdrBoost.targetNitsEstimate) nit)")
                                            : L10n.tr("XDR Parlaklık Artışı (1600 nit)", en: "XDR Brightness Boost (1600 nit)"),
                                        isActive: xdrBoost.isEnabled,
                                        activeColor: .orange
                                    ) {
                                        xdrBoost.toggle()
                                    }

                                    if xdrBoost.isEnabled {
                                        VStack(spacing: 6) {
                                            HStack(spacing: 6) {
                                                ForEach([(750, 1.5), (1000, 2.0), (1600, 3.2)], id: \.0) { preset in
                                                    let selected = abs(xdrBoost.boostMultiplier - preset.1) < 0.08
                                                    Button {
                                                        xdrBoost.boostMultiplier = preset.1
                                                    } label: {
                                                        Text("\(preset.0) nit")
                                                            .font(.system(size: 10.5, weight: .semibold))
                                                            .foregroundColor(selected ? .white : .white.opacity(0.75))
                                                            .frame(maxWidth: .infinity)
                                                            .padding(.vertical, 4)
                                                            .background(
                                                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                                    .fill(selected ? Color.orange.opacity(0.85) : Color.white.opacity(0.09))
                                                            )
                                                    }
                                                    .buttonStyle(.plain)
                                                }
                                            }
                                            Slider(value: $xdrBoost.boostMultiplier, in: 1.0...3.2, step: 0.1)
                                                .controlSize(.mini)
                                                .tint(.orange)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 6)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(Color.orange.opacity(0.10))
                                        )
                                    }
                                }
                            }
                            .padding(.top, 2)
                        }
                    }

                    // Expand / Collapse Chevron
                    if !settings.compactMenuMode {
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                isExpanded.toggle()
                            }
                        } label: {
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(.white.opacity(0.55))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 4)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.045))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75)
                )
        )
        .onAppear {
            localBrightness = display.brightness
            resolutionIndex = Double(currentResolutionIndex)
        }
        .onChange(of: display.brightness) { newVal in
            if !isDraggingBrightness {
                localBrightness = newVal
            }
        }
        .onChange(of: display.currentWidth) { _ in
            if !isDraggingResolution {
                resolutionIndex = Double(currentResolutionIndex)
            }
        }
        .onChange(of: display.currentHeight) { _ in
            if !isDraggingResolution {
                resolutionIndex = Double(currentResolutionIndex)
            }
        }
    }

    private func formatHz(_ hz: Double) -> String {
        let rounded = (hz * 10).rounded() / 10
        if rounded.truncatingRemainder(dividingBy: 1) == 0 {
            return "\(Int(rounded)) Hz"
        }
        return String(format: "%.2f Hz", hz)
    }

    private func rotationLabel(_ deg: Int) -> String {
        switch deg {
        case 0: return L10n.tr("Standart", en: "Standard")
        case 90: return "90°"
        case 180: return "180°"
        case 270: return "270°"
        default: return "\(deg)°"
        }
    }
}

// MARK: - Subcomponents

private struct MenuRow<MenuContent: View>: View {
    let icon: String
    let title: String
    let value: String
    @ViewBuilder let menuContent: () -> MenuContent

    @State private var isHovered = false

    var body: some View {
        Menu {
            menuContent()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 11.5))
                    .foregroundColor(.white.opacity(0.75))
                    .frame(width: 16)

                Text(title)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundColor(.white.opacity(0.92))

                Spacer()

                Text(value)
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.55))

                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(.white.opacity(0.45))
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? Color.white.opacity(0.1) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .onHover { isHovered = $0 }
    }
}

private struct QuickToggleRow: View {
    let icon: String
    let title: String
    let isActive: Bool
    var activeColor: Color = .accentColor
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(isActive ? activeColor : Color.white.opacity(0.14))
                        .frame(width: 20, height: 20)

                    Image(systemName: icon)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(isActive ? .white : .white.opacity(0.75))
                }

                Text(title)
                    .font(.system(size: 12, weight: isActive ? .medium : .regular))
                    .foregroundColor(.white.opacity(isActive ? 0.96 : 0.78))

                Spacer()

                if isActive {
                    Circle()
                        .fill(activeColor)
                        .frame(width: 5, height: 5)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovered ? Color.white.opacity(0.09) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

extension Collection {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
