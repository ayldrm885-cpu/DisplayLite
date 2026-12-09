import SwiftUI
import CoreGraphics

enum SettingsTab: String, CaseIterable, Identifiable {
    case displays = "displays"
    case app      = "app"
    case menu     = "menu"
    case keyboard = "keyboard"
    case about    = "about"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .displays: return L10n.tr("Ekranlar", en: "Displays")
        case .app:      return L10n.tr("Uygulama", en: "App")
        case .menu:     return L10n.tr("Menü", en: "Menu")
        case .keyboard: return L10n.tr("Klavye", en: "Keyboard")
        case .about:    return L10n.tr("Hakkında", en: "About")
        }
    }

    var icon: String {
        switch self {
        case .displays: return "display.2"
        case .app:      return "slider.horizontal.3"
        case .menu:     return "menubar.dock.rectangle"
        case .keyboard: return "keyboard"
        case .about:    return "info.circle"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var manager: DisplayManager
    @ObservedObject var settings: AppSettings
    @ObservedObject private var brightnessKeys = BrightnessKeyInterceptor.shared
    @ObservedObject private var xdrBoost = XDRBoostController.shared

    @State private var selectedTab: SettingsTab = .displays
    @State private var selectedDisplayID: CGDirectDisplayID? = nil // nil = Genel Bakış

    var body: some View {
        HStack(spacing: 0) {
            // MARK: - Sidebar
            VStack(alignment: .leading, spacing: 4) {
                ForEach(SettingsTab.allCases) { tab in
                    Button {
                        selectedTab = tab
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 13.5))
                                .foregroundColor(selectedTab == tab ? .accentColor : .white.opacity(0.7))
                                .frame(width: 20)
                            Text(tab.title)
                                .font(.system(size: 13, weight: selectedTab == tab ? .semibold : .regular))
                                .foregroundColor(.white.opacity(selectedTab == tab ? 0.98 : 0.78))
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(selectedTab == tab ? Color.white.opacity(0.12) : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Divider().background(Color.white.opacity(0.1))

                HStack(spacing: 6) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.green)
                    Text(L10n.tr("Ücretsiz • Açık Kaynak", en: "Free • Open Source"))
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.6))
                }
                .padding(.horizontal, 10)
                .padding(.top, 4)
            }
            .padding(12)
            .frame(width: 176)
            .background(Color.black.opacity(0.28))

            Divider().background(Color.white.opacity(0.1))

            // MARK: - Main Content
            Group {
                switch selectedTab {
                case .displays:
                    displaysTabView
                case .app:
                    appTabView
                case .menu:
                    menuTabView
                case .keyboard:
                    keyboardTabView
                case .about:
                    aboutTabView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: NSColor(white: 0.11, alpha: 1.0)))
        }
        .frame(minWidth: 700, minHeight: 490)
        .preferredColorScheme(.dark)
    }

    // MARK: - 1. Ekranlar Tab (BetterDisplay-style top bar: Genel Bakış + each display)

    private var visibleDisplaysInSettings: [DisplayItem] {
        if settings.showDisabledDisplaysInSettings {
            return manager.displays
        }
        return manager.displays.filter { $0.isEnabled }
    }

    private var displaysTabView: some View {
        VStack(spacing: 0) {
            // Top display switcher strip
            HStack(spacing: 22) {
                TopDisplayTabButton(
                    icon: "list.bullet.circle.fill",
                    title: L10n.tr("Genel bakış", en: "Overview"),
                    isSelected: selectedDisplayID == nil,
                    accentFill: true
                ) {
                    selectedDisplayID = nil
                }

                Divider().frame(height: 36).background(Color.white.opacity(0.14))

                ForEach(visibleDisplaysInSettings) { display in
                    TopDisplayTabButton(
                        icon: display.isBuiltin ? "laptopcomputer" : "display",
                        title: display.name,
                        isSelected: selectedDisplayID == display.id,
                        accentFill: false,
                        isMuted: !display.isEnabled
                    ) {
                        selectedDisplayID = display.id
                    }
                }
            }
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(Color.black.opacity(0.22))

            Divider().background(Color.white.opacity(0.1))

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let selectedID = selectedDisplayID,
                       let display = manager.displays.first(where: { $0.id == selectedID }) {
                        displayDetailView(for: display)
                    } else {
                        displaysOverviewView
                    }
                }
                .padding(20)
            }
        }
    }

    private var displaysOverviewView: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard {
                ForEach(Array(visibleDisplaysInSettings.enumerated()), id: \.element.id) { idx, display in
                    if idx > 0 {
                        Divider().background(Color.white.opacity(0.08))
                    }
                    HStack(spacing: 10) {
                        Image(systemName: display.isBuiltin ? "laptopcomputer" : "display")
                            .font(.system(size: 14))
                            .foregroundColor(display.isEnabled ? .accentColor : .white.opacity(0.4))
                            .frame(width: 22)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(display.name)
                                    .font(.system(size: 13, weight: .medium))
                                if display.isMain && display.isEnabled {
                                    Text(L10n.tr("Ana Ekran", en: "Main Display"))
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundColor(.accentColor)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(Color.accentColor.opacity(0.16))
                                        .clipShape(Capsule())
                                }
                                if !display.isEnabled {
                                    Text(L10n.tr("Devre Dışı", en: "Disabled"))
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundColor(.orange)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(Color.orange.opacity(0.16))
                                        .clipShape(Capsule())
                                }
                            }
                            Text(display.isEnabled
                                 ? "\(display.resolutionText) • \(display.refreshRateText)\(display.isHiDPI ? " • HiDPI" : "")"
                                 : L10n.tr("Ekran şu anda kapalı (bağlantısı yazılımsal olarak kesildi)", en: "Display is currently disabled (software disconnected)"))
                                .font(.system(size: 11))
                                .foregroundColor(.white.opacity(0.55))
                        }

                        Spacer()

                        Toggle("", isOn: Binding(
                            get: { display.isEnabled },
                            set: { manager.setDisplayEnabled(display.id, enabled: $0) }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                        .disabled(display.isEnabled && manager.displays.filter { $0.isEnabled && !$0.isMirrored }.count <= 1)

                        Button {
                            selectedDisplayID = display.id
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.white.opacity(0.45))
                                .frame(width: 20, height: 24)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 4)
                }
            }

            SettingsCard {
                SettingsToggleRow(
                    title: L10n.tr("Ayarlar'da şu anda kapalı (bağlantısı kesilmiş) ekranları göster", en: "Show currently disabled displays in Settings"),
                    subtitle: L10n.tr("DisplayLite ile kapattığın ekranları listede tutar ve tek tıkla geri açmanı sağlar.", en: "Keeps displays disabled by DisplayLite in the list so you can re-enable them with one click."),
                    isOn: $settings.showDisabledDisplaysInSettings
                )
            }

            if manager.displays.contains(where: { !$0.isEnabled }) {
                HStack {
                    Spacer()
                    Button(L10n.tr("Tüm Kapalı Ekranları Geri Aç", en: "Restore All Disabled Displays")) {
                        manager.restoreAllDisplays()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private func displayDetailView(for display: DisplayItem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard {
                SettingsToggleRow(
                    title: "\(display.name) Etkin",
                    subtitle: display.isEnabled
                        ? "Kapatıldığında ekran tamamen kararır, imleç bu ekrana geçmez ve pencereler diğer ekrana taşınır."
                        : "Bu ekran şu anda kapalı. Açmak için anahtarı etkinleştirin.",
                    isOn: Binding(
                        get: { display.isEnabled },
                        set: { manager.setDisplayEnabled(display.id, enabled: $0) }
                    )
                )
                .disabled(display.isEnabled && manager.displays.filter { $0.isEnabled && !$0.isMirrored }.count <= 1)
            }

            if display.isEnabled {
                SettingsCard {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Parlaklık Kontrol Yöntemi")
                                .font(.system(size: 13, weight: .medium))
                            Text(backendDescription(for: display))
                                .font(.system(size: 11))
                                .foregroundColor(.white.opacity(0.55))
                        }
                        Spacer()
                        Text("\(Int((display.brightness * 100).rounded()))% • \(display.currentNits) nit")
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundColor(.accentColor)
                    }

                    if !display.isBuiltin {
                        Divider().background(Color.white.opacity(0.08))
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Maksimum Parlaklık Referansı (nit)")
                                    .font(.system(size: 13, weight: .medium))
                                Text("Üst OSD animasyonunda gösterilen nit değerini monitörün gerçek SDR parlaklığına göre kalibre eder.")
                                    .font(.system(size: 11))
                                    .foregroundColor(.white.opacity(0.55))
                            }
                            Spacer()
                            Stepper(
                                "\(display.maxNits) nit",
                                value: Binding(
                                    get: { display.maxNits },
                                    set: { manager.setCustomMaxNits($0, for: display.id) }
                                ),
                                in: 150...1600,
                                step: 10
                            )
                            .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                        }
                    }

                    if display.supportsAutoBrightness {
                        Divider().background(Color.white.opacity(0.08))
                        SettingsToggleRow(
                            title: "Otomatik Parlaklık",
                            subtitle: "Ortam ışığına göre dahili ekran parlaklığını otomatik ayarlar.",
                            isOn: Binding(
                                get: { display.autoBrightnessEnabled },
                                set: { manager.setAutoBrightness($0, for: display.id) }
                            )
                        )
                    }
                }

                if display.isBuiltin && xdrBoost.supportsXDR(displayID: display.id) {
                    SettingsCard {
                        SettingsToggleRow(
                            title: "XDR Parlaklık Artışı (1600 Nit • EDR)",
                            subtitle: "Güneş ışığı veya yüksek parlaklık gerektiğinde 1×1 piksel EDR tetikleyici ve donanım Gamma tablosuyla 500 nit SDR sınırını 1600 nite kadar çıkarır. Mission Control ve alan geçişlerinde beyaz ekran yapmaz, kapalıyken 0 kaynak tüketir.",
                            isOn: Binding(
                                get: { xdrBoost.isEnabled },
                                set: { $0 ? xdrBoost.enable() : xdrBoost.disable() }
                            )
                        )

                        Divider().background(Color.white.opacity(0.08))

                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("Hedef Parlaklık")
                                    .font(.system(size: 12.5, weight: .medium))
                                Spacer()
                                Text("~\(xdrBoost.targetNitsEstimate) nit (\(String(format: "%.1fx", xdrBoost.boostMultiplier)))")
                                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                    .foregroundColor(.orange)
                            }
                            Slider(value: $xdrBoost.boostMultiplier, in: 1.0...3.2, step: 0.1)
                                .tint(.orange)
                            HStack(spacing: 8) {
                                ForEach([(750, 1.5), (1000, 2.0), (1600, 3.2)], id: \.0) { preset in
                                    Button("\(preset.0) nit") {
                                        xdrBoost.boostMultiplier = preset.1
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(abs(xdrBoost.boostMultiplier - preset.1) < 0.08 ? .orange : .secondary)
                                }
                            }
                        }

                        Divider().background(Color.white.opacity(0.08))

                        SettingsToggleRow(
                            title: "Açarken SDR parlaklığını %100 yap",
                            subtitle: "XDR Boost kapatıldığında önceki parlaklık seviyesini otomatik geri yükler.",
                            isOn: $xdrBoost.autoMaxSDRBrightness
                        )

                        Divider().background(Color.white.opacity(0.08))

                        SettingsToggleRow(
                            title: "Düşük Güç Modunda otomatik duraklat",
                            subtitle: "Pil tasarrufu açıldığında XDR Boost'u otomatik durdurur.",
                            isOn: $xdrBoost.pauseOnLowPower
                        )
                    }
                }

                SettingsCard {
                    HStack {
                        Text("Çözünürlük & Yenileme")
                            .font(.system(size: 13, weight: .medium))
                        Spacer()
                        Text("\(display.resolutionText) • \(display.refreshRateText)")
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundColor(.white.opacity(0.65))
                    }

                    Divider().background(Color.white.opacity(0.08))

                    SettingsToggleRow(
                        title: "Yüksek Çözünürlük (HiDPI)",
                        subtitle: "Daha keskin metin ve arayüz için Retina ölçekleme kullanır.",
                        isOn: Binding(
                            get: { display.isHiDPI },
                            set: { manager.setHiDPI($0, for: display.id) }
                        )
                    )

                    if display.supportsNotchToggle {
                        Divider().background(Color.white.opacity(0.08))
                        SettingsToggleRow(
                            title: "Ekran Çentiği Alanını Kullan",
                            subtitle: "Kapatıldığında menü çubuğu çentiğin altına inerek tam 16:10 çentiksiz görünüm verir.",
                            isOn: Binding(
                                get: { display.isNotchEnabled },
                                set: { manager.setNotchEnabled($0, for: display.id) }
                            )
                        )
                    }

                    if !display.isMain && manager.displays.filter({ $0.isEnabled && !$0.isMirrored }).count > 1 {
                        Divider().background(Color.white.opacity(0.08))
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Ana Ekran")
                                    .font(.system(size: 13, weight: .medium))
                                Text("Dock ve menü çubuğunun öncelikli konumunu bu ekrana taşır.")
                                    .font(.system(size: 11))
                                    .foregroundColor(.white.opacity(0.55))
                            }
                            Spacer()
                            Button("Ana Ekran Yap") {
                                manager.setMainDisplay(display.id)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
        }
    }

    private func backendDescription(for display: DisplayItem) -> String {
        if display.isBuiltin {
            return "Apple DisplayServices donanımsal arka ışık kontrolü aktif."
        } else if display.supportsDDC && settings.preferDDCWhenAvailable {
            return "Apple Silicon IOAVService donanımsal DDC/CI parlaklık kontrolü aktif."
        } else {
            return "Monitör HDMI/DDC yanıtı vermediği için renk profilini koruyan akıcı Gamma LUT parlaklık kontrolü aktif."
        }
    }

    // MARK: - 2. Uygulama Tab

    private var appTabView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(L10n.tr("Uygulama Ayarları", en: "App Settings"))
                    .font(.system(size: 17, weight: .semibold))

                SettingsCard {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.tr("Dil / Language", en: "Language / Dil"))
                                .font(.system(size: 13, weight: .medium))
                            Text(L10n.tr("Arayüz dilini seçin (varsayılan: macOS sistem dili).", en: "Choose interface language (default: macOS system language)."))
                                .font(.system(size: 11))
                                .foregroundColor(.white.opacity(0.55))
                        }
                        Spacer()
                        Picker("", selection: $settings.appLanguage) {
                            ForEach(AppLanguage.allCases) { lang in
                                Text(lang.displayName).tag(lang)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 170)
                        .onChange(of: settings.appLanguage) { _ in
                            manager.refreshDisplays(probeDDC: false)
                        }
                    }

                    Divider().background(Color.white.opacity(0.08))

                    SettingsToggleRow(
                        title: L10n.tr("Oturum açılışında otomatik başlat", en: "Launch at login"),
                        subtitle: L10n.tr("Mac açıldığında DisplayLite arka planda menü çubuğunda otomatik başlar.", en: "Starts DisplayLite automatically in the menu bar when you log in."),
                        isOn: $settings.launchAtLogin
                    )

                    Divider().background(Color.white.opacity(0.08))

                    SettingsToggleRow(
                        title: L10n.tr("Harici monitör çıkınca dahili ekranı otomatik geri aç", en: "Auto re-enable built-in display on disconnect"),
                        subtitle: L10n.tr("Güvenlik koruması: Tek açık monitörün kablosu çıkarsa MacBook ekranı anında geri açılır.", en: "Safety guard: immediately turns the MacBook display back on if your last external monitor is unplugged."),
                        isOn: $settings.autoReenableBuiltinOnDisconnect
                    )

                    Divider().background(Color.white.opacity(0.08))

                    SettingsToggleRow(
                        title: L10n.tr("Uygulamadan çıkarken kapalı ekranları geri aç", en: "Restore disabled displays on quit"),
                        subtitle: L10n.tr("DisplayLite kapatıldığında devre dışı bırakılmış ekranları otomatik yeniden etkinleştirir.", en: "Automatically re-enables any disabled displays when quitting DisplayLite."),
                        isOn: $settings.restoreDisplaysOnQuit
                    )
                }

                SettingsCard {
                    SettingsToggleRow(
                        title: L10n.tr("Harici monitörlerde mümkünse DDC/CI kullan", en: "Use hardware DDC/CI on external displays"),
                        subtitle: L10n.tr("DisplayPort/USB-C ve M1 Pro/Max dahili HDMI (0xB7) üzerinden doğrudan donanım parlaklığını kontrol eder; destek yoksa akıcı Gamma karartmaya geçer.", en: "Controls native monitor backlight via DDC/CI over DisplayPort/USB-C and Apple Silicon HDMI (0xB7), falling back to smooth Gamma LUT when unsupported."),
                        isOn: $settings.preferDDCWhenAvailable
                    )

                    Divider().background(Color.white.opacity(0.08))

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.tr("Harici Parlaklık Kalibrasyonunu Sıfırla", en: "Reset External Brightness Calibration"))
                                .font(.system(size: 13, weight: .medium))
                            Text(L10n.tr("Tüm harici monitörlerin Gamma/renk tablosunu %100 varsayılana döndürür.", en: "Restores default 100% Gamma/ColorSync table on all external monitors."))
                                .font(.system(size: 11))
                                .foregroundColor(.white.opacity(0.55))
                        }
                        Spacer()
                        Button(L10n.tr("Sıfırla", en: "Reset")) {
                            GammaController.shared.restoreAll()
                            for d in manager.displays where !d.isBuiltin {
                                AppSettings.shared.saveGammaBrightness(1.0, for: d.id)
                            }
                            manager.refreshDisplays(probeDDC: false)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .padding(20)
        }
    }

    // MARK: - 3. Menü Tab

    private var menuTabView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(L10n.tr("Menü Çubuğu Görünümü", en: "Menu Bar Layout"))
                    .font(.system(size: 17, weight: .semibold))

                SettingsCard {
                    SettingsToggleRow(
                        title: L10n.tr("Kompakt menü modu", en: "Compact menu mode"),
                        subtitle: L10n.tr("Yalnızca ekran aç/kapa anahtarları ve parlaklık kaydırıcılarını gösterir.", en: "Shows only display switches and brightness sliders."),
                        isOn: $settings.compactMenuMode
                    )

                    Divider().background(Color.white.opacity(0.08))

                    SettingsToggleRow(
                        title: L10n.tr("Çözünürlük kaydırıcısını göster", en: "Show resolution slider"),
                        subtitle: L10n.tr("Her ekran kartında hızlı ölçekli çözünürlük kaydırıcısı gösterir.", en: "Shows quick scaled resolution slider on each display card."),
                        isOn: $settings.showResolutionSlider
                    )

                    Divider().background(Color.white.opacity(0.08))

                    SettingsToggleRow(
                        title: L10n.tr("Yenileme hızı satırını göster", en: "Show refresh rate row"),
                        subtitle: L10n.tr("Hz değiştirme menüsünü (60/120/144Hz) gösterir.", en: "Shows refresh rate picker (60/120/144Hz)."),
                        isOn: $settings.showRefreshRateRow
                    )

                    Divider().background(Color.white.opacity(0.08))

                    SettingsToggleRow(
                        title: L10n.tr("Ekran yansıtma satırını göster", en: "Show mirroring row"),
                        subtitle: L10n.tr("Çoklu ekranlarda hızlı yansıtma / genişletme seçimi sunar.", en: "Quickly toggle mirroring or extended desktop."),
                        isOn: $settings.showMirrorRow
                    )

                    Divider().background(Color.white.opacity(0.08))

                    SettingsToggleRow(
                        title: L10n.tr("Ekran döndürme satırını göster", en: "Show rotation row"),
                        subtitle: L10n.tr("0°, 90°, 180°, 270° döndürme menüsünü gösterir.", en: "Shows 0°, 90°, 180°, 270° display rotation picker."),
                        isOn: $settings.showRotationRow
                    )

                    Divider().background(Color.white.opacity(0.08))

                    SettingsToggleRow(
                        title: L10n.tr("Ekran çentiği (Notch) düğmesini göster", en: "Show notch toggle"),
                        subtitle: L10n.tr("Çentikli MacBook ekranında çentik aç/kapat hızlı düğmesini gösterir.", en: "Shows quick notch hide/show toggle on MacBooks with a notch."),
                        isOn: $settings.showNotchToggle
                    )

                    Divider().background(Color.white.opacity(0.08))

                    SettingsToggleRow(
                        title: L10n.tr("Hızlı işlem düğmelerini göster", en: "Show quick action toggles"),
                        subtitle: L10n.tr("HiDPI, Ana Ekran, Otomatik Parlaklık ve XDR Boost hızlı düğmelerini gösterir.", en: "Shows HiDPI, Main Display, Auto Brightness, and XDR Boost toggles."),
                        isOn: $settings.showQuickActions
                    )
                }
            }
            .padding(20)
        }
    }

    // MARK: - 4. Klavye Tab

    private var keyboardTabView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(L10n.tr("Klavye & Parlaklık OSD", en: "Keyboard & Brightness OSD"))
                    .font(.system(size: 17, weight: .semibold))

                SettingsCard {
                    SettingsToggleRow(
                        title: L10n.tr("Fiziksel parlaklık tuşları (F1/F2) imlecin olduğu ekranı kontrol etsin", en: "Route physical brightness keys (F1/F2) to cursor display"),
                        subtitle: L10n.tr("İmleç harici monitördeyken harici monitörün, MacBook ekranındayken dahili ekranın parlaklığını ayarlar.", en: "Controls whichever display your mouse cursor is currently on."),
                        isOn: $settings.interceptBrightnessKeys
                    )

                    Divider().background(Color.white.opacity(0.08))

                    SettingsToggleRow(
                        title: L10n.tr("Parlaklık değişiminde üst OSD animasyonunu göster", en: "Show top Brightness OSD overlay"),
                        subtitle: L10n.tr("Monitör adı, yüzde ve nit değerini hedef ekranın üst ortasında gösterir.", en: "Displays monitor name, percentage, and nits at the top-center of the target screen."),
                        isOn: $settings.showBrightnessOSD
                    )

                    if settings.interceptBrightnessKeys {
                        Divider().background(Color.white.opacity(0.08))
                        HStack(spacing: 12) {
                            Image(systemName: brightnessKeys.hasAccessibilityPermission ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .font(.system(size: 16))
                                .foregroundColor(brightnessKeys.hasAccessibilityPermission ? .green : .orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(brightnessKeys.hasAccessibilityPermission
                                     ? L10n.tr("Erişilebilirlik İzni Aktif", en: "Accessibility Permission Granted")
                                     : L10n.tr("Fiziksel F1/F2 Tuşları İçin Erişilebilirlik İzni Gerekli", en: "Accessibility Permission Needed for F1/F2 Keys"))
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text(brightnessKeys.hasAccessibilityPermission
                                     ? L10n.tr("Fiziksel parlaklık tuşları imleçteki ekrana yönlendiriliyor.", en: "Physical brightness keys are routed to the cursor display.")
                                     : L10n.tr("macOS, F1/F2 parlaklık tuşlarını yakalamak için DisplayLite'a Erişilebilirlik izni ister.", en: "macOS requires Accessibility access for DisplayLite to intercept F1/F2 keys."))
                                    .font(.system(size: 11))
                                    .foregroundColor(.white.opacity(0.6))
                            }
                            Spacer()
                            if !brightnessKeys.hasAccessibilityPermission {
                                Button(L10n.tr("İzin Ver", en: "Grant Access")) {
                                    brightnessKeys.requestAccessibilityPermission()
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                        }
                    }
                }

                SettingsCard {
                    SettingsToggleRow(
                        title: L10n.tr("Genel (Global) ekran kısayollarını etkinleştir", en: "Enable global display hotkeys"),
                        subtitle: L10n.tr("Ekran kapatma, acil geri açma ve ana ekran değiştirme kısayolları erişilebilirlik izni olmadan çalışır.", en: "Display toggle, emergency restore, and XDR Boost shortcuts work without Accessibility permission."),
                        isOn: $settings.enableGlobalHotkeys
                    )
                }

                SettingsCard {
                    ShortcutRow(title: L10n.tr("İmleçteki Ekran Parlaklığını Değiştir", en: "Adjust Cursor Display Brightness"), shortcut: "F1 / F2")
                    Divider().background(Color.white.opacity(0.08))
                    ShortcutRow(title: L10n.tr("İnce Parlaklık Ayarı (1/4 Adım)", en: "Fine Brightness Step (1/4)"), shortcut: "⌥ ⇧ F1 / F2")
                    Divider().background(Color.white.opacity(0.08))
                    ShortcutRow(title: L10n.tr("Dahili Ekranı Kapat / Aç", en: "Toggle Built-in Display"), shortcut: "⌃ ⌥ ⌘ D")
                    Divider().background(Color.white.opacity(0.08))
                    ShortcutRow(title: L10n.tr("Tüm Ekranları Acil Geri Aç", en: "Emergency Restore All Displays"), shortcut: "⌃ ⌥ ⌘ R")
                    Divider().background(Color.white.opacity(0.08))
                    ShortcutRow(title: L10n.tr("Ana Ekranı Değiştir", en: "Cycle Main Display"), shortcut: "⌃ ⌥ ⌘ M")
                    Divider().background(Color.white.opacity(0.08))
                    ShortcutRow(title: L10n.tr("XDR Parlaklık Artışı (1600 nit) Aç / Kapat", en: "Toggle XDR Brightness Boost (1600 nit)"), shortcut: "⌃ ⌥ ⌘ X")
                }
            }
            .padding(20)
        }
        .onAppear {
            brightnessKeys.refreshPermissionStatus()
        }
    }

    // MARK: - 5. Hakkında Tab

    private var aboutTabView: some View {
        VStack(spacing: 14) {
            Spacer()
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor, Color.blue.opacity(0.65)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 72, height: 72)
                Image(systemName: "display.2")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundColor(.white)
            }

            Text("DisplayLite")
                .font(.system(size: 22, weight: .bold))

            Text(L10n.tr("Sürüm 1.0 • Ücretsiz & Açık Kaynak (MIT) • Apple Silicon", en: "Version 1.0 • Free & Open Source (MIT) • Apple Silicon"))
                .font(.system(size: 12.5))
                .foregroundColor(.white.opacity(0.6))

            Text(L10n.tr(
                "macOS için hafif, ücretsiz ve açık kaynaklı ekran kontrol aracı.\nDahili ekranı yazılımsal kapatma, donanımsal DDC/CI parlaklık (HDMI 0xB7 dahil), imleç takipli F1/F2 + nit OSD, çözünürlük/HiDPI/çentik/Hz ve Metal XDR 1600 nit boost.",
                en: "Lightweight, free, open-source display controller for macOS.\nSoftware built-in display disconnect with HDMI auto-recovery, hardware DDC/CI brightness (including Apple Silicon HDMI 0xB7), cursor-following F1/F2 + nit OSD, resolution/HiDPI/notch/Hz, and Metal XDR 1600 nit boost."
            ))
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
                .padding(.top, 4)

            Spacer()
        }
        .padding(24)
    }
}

// MARK: - Helper Components

private struct TopDisplayTabButton: View {
    let icon: String
    let title: String
    let isSelected: Bool
    let accentFill: Bool
    var isMuted: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    if accentFill {
                        Circle()
                            .fill(isSelected ? Color.accentColor : Color.white.opacity(0.14))
                            .frame(width: 34, height: 34)
                        Image(systemName: "list.bullet")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                    } else {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isSelected ? Color.accentColor.opacity(0.22) : Color.clear)
                            .frame(width: 44, height: 34)
                        Image(systemName: icon)
                            .font(.system(size: 22, weight: .light))
                            .foregroundColor(
                                isMuted ? .white.opacity(0.32) : (isSelected ? .accentColor : .white.opacity(0.78))
                            )
                    }
                }
                Text(title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    .foregroundColor(isSelected ? .white : .white.opacity(0.65))
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct SettingsCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.white.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75)
                )
        )
    }
}

private struct SettingsToggleRow: View {
    let title: String
    let subtitle: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white.opacity(0.95))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Toggle("", isOn: $isOn)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
        }
    }
}

private struct ShortcutRow: View {
    let title: String
    let shortcut: String

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 13, weight: .medium))
            Spacer()
            Text(shortcut)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundColor(.white.opacity(0.9))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }
}
