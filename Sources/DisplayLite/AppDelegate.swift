import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var settingsWindow: NSWindow?
    private var eventMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Keep app strictly in Menu Bar (hidden from Dock & Cmd+Tab)
        NSApp.setActivationPolicy(.accessory)

        setupStatusItem()
        setupPopover()
        setupHotkeys()
        BrightnessKeyInterceptor.shared.start()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(hotkeysSettingsChanged),
            name: .hotkeysSettingsChanged,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(brightnessKeysSettingChanged),
            name: .brightnessKeysSettingChanged,
            object: nil
        )

        // Friendly one-time onboarding prompt for physical F1/F2 Accessibility permission
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.promptAccessibilityOnboardingIfNeeded()
        }
    }

    private func promptAccessibilityOnboardingIfNeeded() {
        let settings = AppSettings.shared
        guard settings.interceptBrightnessKeys,
              !settings.didPromptAccessibilityOnLaunch,
              !BrightnessKeyInterceptor.shared.hasAccessibilityPermission else { return }

        settings.didPromptAccessibilityOnLaunch = true

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.tr(
            "Fiziksel Parlaklık Tuşları (F1/F2) İçin İzin",
            en: "Accessibility Permission for Brightness Keys (F1/F2)"
        )
        alert.informativeText = L10n.tr(
            "DisplayLite'ın fiziksel F1/F2 parlaklık tuşlarıyla imlecin bulunduğu monitörün parlaklığını donanımsal olarak değiştirebilmesi için macOS Erişilebilirlik iznine ihtiyacı vardır.\n\nBu izni şimdi verebilir veya daha sonra Ayarlar → Klavye bölümünden etkinleştirebilirsin. (Ekran kapatma ve menü kontrolleri izin olmadan da çalışır.)",
            en: "DisplayLite needs macOS Accessibility permission to intercept your physical F1/F2 brightness keys and control whichever display your cursor is on.\n\nYou can grant it now or enable it later in Settings → Keyboard. (Display disconnect and menu bar controls work without this permission.)"
        )
        alert.addButton(withTitle: L10n.tr("İzin Ver (Ayarları Aç)", en: "Grant Permission"))
        alert.addButton(withTitle: L10n.tr("Daha Sonra", en: "Later"))

        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            BrightnessKeyInterceptor.shared.requestAccessibilityPermission()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        HotkeyManager.shared.stop()
        BrightnessKeyInterceptor.shared.stop()
        MainActor.assumeIsolated {
            XDRBoostController.shared.tearDownForQuit()
        }
        DisplayManager.shared.handleApplicationWillTerminate()
    }

    // MARK: - Menu Bar Item

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }

        if let img = NSImage(systemSymbolName: "display.2", accessibilityDescription: "DisplayLite") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            button.image = img.withSymbolConfiguration(cfg)
            button.image?.isTemplate = true
        } else {
            button.title = "Ekran"
        }

        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.toolTip = "DisplayLite — Ekran Kontrolü"
    }

    private func setupPopover() {
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.delegate = self
        pop.contentSize = NSSize(width: 340, height: 600)

        let rootView = PopoverView(
            manager: DisplayManager.shared,
            settings: AppSettings.shared,
            onOpenSettings: { [weak self] in
                self?.closePopover()
                self?.openSettingsWindow()
            },
            onQuit: {
                NSApp.terminate(nil)
            },
            onPreferredHeightChange: { [weak self] newHeight in
                DispatchQueue.main.async {
                    guard let pop = self?.popover else { return }
                    let target = NSSize(width: 340, height: newHeight.rounded())
                    if abs(pop.contentSize.height - target.height) > 2 {
                        pop.contentSize = target
                    }
                }
            }
        )

        let hosting = NSHostingController(rootView: rootView)
        pop.contentViewController = hosting
        self.popover = pop
    }

    private func setupHotkeys() {
        HotkeyManager.shared.onAction = { action in
            switch action {
            case .toggleBuiltinDisplay:
                DisplayManager.shared.toggleBuiltinDisplay()
            case .restoreAllDisplays:
                DisplayManager.shared.restoreAllDisplays()
            case .cycleMainDisplay:
                DisplayManager.shared.cycleMainDisplay()
            case .toggleXDRBoost:
                Task { @MainActor in
                    XDRBoostController.shared.toggle()
                }
            }
        }
        HotkeyManager.shared.start()
    }

    @objc private func hotkeysSettingsChanged() {
        HotkeyManager.shared.start()
    }

    @objc private func brightnessKeysSettingChanged() {
        BrightnessKeyInterceptor.shared.start()
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover()
            return
        }

        if event.type == .rightMouseUp {
            closePopover()
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    private func togglePopover() {
        if popover.isShown {
            closePopover()
        } else {
            showPopover()
        }
    }

    private func showPopover() {
        guard let button = statusItem.button else { return }
        DisplayManager.shared.refreshDisplays(probeDDC: false)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()

        // Close popover if user clicks outside
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            if self?.popover.isShown == true {
                self?.closePopover()
            }
        }
    }

    private func closePopover() {
        popover.performClose(nil)
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }

    func popoverDidClose(_ notification: Notification) {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }

    // MARK: - Right-Click Context Menu

    private func showContextMenu() {
        let menu = NSMenu()
        let builtin = DisplayManager.shared.displays.first(where: { $0.isBuiltin })
        let toggleTitle = (builtin?.isEnabled == false)
            ? L10n.tr("Dahili Ekranı Aç (⌃⌥⌘D)", en: "Enable Built-in Display (⌃⌥⌘D)")
            : L10n.tr("Dahili Ekranı Kapat (⌃⌥⌘D)", en: "Disable Built-in Display (⌃⌥⌘D)")

        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(menuToggleBuiltin), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        let restoreItem = NSMenuItem(
            title: L10n.tr("Tüm Ekranları Geri Aç (⌃⌥⌘R)", en: "Restore All Displays (⌃⌥⌘R)"),
            action: #selector(menuRestoreAll),
            keyEquivalent: ""
        )
        restoreItem.target = self
        menu.addItem(restoreItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: L10n.tr("Ayarlar...", en: "Settings..."),
            action: #selector(menuOpenSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: L10n.tr("DisplayLite'tan Çık", en: "Quit DisplayLite"),
            action: #selector(menuQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuToggleBuiltin() {
        DisplayManager.shared.toggleBuiltinDisplay()
    }

    @objc private func menuRestoreAll() {
        DisplayManager.shared.restoreAllDisplays()
    }

    @objc private func menuOpenSettings() {
        openSettingsWindow()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }

    // MARK: - Settings Window

    func openSettingsWindow() {
        if let win = settingsWindow {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let content = SettingsView(
            manager: DisplayManager.shared,
            settings: AppSettings.shared
        )
        let hosting = NSHostingController(rootView: content)
        let win = NSWindow(contentViewController: hosting)
        win.title = "DisplayLite Ayarları"
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.isMovableByWindowBackground = true
        win.appearance = NSAppearance(named: .darkAqua)
        win.setContentSize(NSSize(width: 720, height: 500))
        win.center()
        win.isReleasedWhenClosed = false
        self.settingsWindow = win

        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
