# DisplayLite

A lightweight (~3 MB), free, and open-source macOS menu bar app for Apple Silicon Macs to manage your built-in and external displays — without paywalls or subscriptions.

## What DisplayLite Can Do

- **Turn off your MacBook screen with one switch:** Works like open-lid clamshell mode — the built-in display powers down completely while keeping your keyboard, trackpad, Touch ID, and cooling airflow usable.
- **Automatic safety recovery:** Never lets you turn off your last screen. If you unplug your external monitor while the MacBook screen is off, the built-in display automatically turns back on right away.
- **Hardware brightness control (DDC/CI):** Controls real hardware backlight brightness on external monitors over DisplayPort, USB-C, and Apple Silicon built-in HDMI ports (automatically falls back to smooth Gamma dimming if a monitor doesn't support DDC/CI).
- **Cursor-aware `F1` / `F2` brightness keys + OSD:** Pressing your Mac's physical brightness keys automatically adjusts whichever screen your mouse cursor is on, with a clean floating top indicator showing the monitor name, percentage, and nits.
- **Resolution, HiDPI, Refresh Rate, Notch & Rotation:** Quickly change scaled resolution, toggle HiDPI, hide or show the MacBook notch, switch refresh rates (60/120/144 Hz, etc.), rotate screens, mirror displays, or set your main display.
- **XDR Brightness Boost (up to 1600 nits):** Optional Metal Overlay EDR boost for Liquid Retina XDR MacBooks (`750 / 1000 / 1600 nit` presets). Uses zero extra CPU/GPU resources while turned off.
- **Auto Language (English & Turkish):** Automatically matches your macOS language (or switch manually in Settings).

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `F1` / `F2` | Change brightness on the screen under your cursor |
| `⌥ ⇧ F1` / `F2` | Fine brightness adjustment (1/4 step) |
| `⌃ ⌥ ⌘ D` | Turn Built-in Display Off / On |
| `⌃ ⌥ ⌘ R` | Emergency Restore All Displays |
| `⌃ ⌥ ⌘ M` | Switch Main Display |
| `⌃ ⌥ ⌘ X` | Toggle XDR Brightness Boost (1600 nit) |

## Download & Install

### Easy Install (Prebuilt App)
1. Download `DisplayLite-v1.0.0-macOS-arm64.zip` from the [Releases](../../releases) page and unzip it.
2. Move `DisplayLite.app` into your `/Applications` folder.
3. Because this free open-source build is ad-hoc signed, run this once in Terminal so macOS lets it open:
   ```bash
   xattr -cr /Applications/DisplayLite.app
   ```
4. Open `DisplayLite` from `/Applications`.

> **Note on `F1` / `F2` keys:** Display disconnect, DDC brightness, resolution, and XDR Boost work immediately with no permissions. To also use your physical `F1`/`F2` keys on whichever display your cursor is on, grant **Accessibility** permission when prompted (or in *Settings → Keyboard*).

### Build from Source
Requires macOS 13+ on Apple Silicon and Xcode Command Line Tools (`xcode-select --install`).

```bash
zsh build_app.sh
open dist/DisplayLite.app
```

## Feature Requests & Updates

This project is actively used and maintained. If you have useful feature ideas or encounter an issue with a specific monitor or macOS version, feel free to open an **Issue** — we are happy to keep improving and updating DisplayLite with new features that help everyday Mac users!

---

## Türkçe Özet

**DisplayLite**, Apple Silicon Mac'ler için tamamen ücretsiz, reklamsız ve açık kaynaklı (~3 MB) bir menü çubuğu ekran yöneticisidir.

- **Tek anahtarla MacBook ekranını kapatma:** Kapak açıkken dahili ekranı tamamen kapatır (harici monitör kablosu çıkarsa dahili ekranı otomatik geri açar).
- **Gerçek donanımsal parlaklık (DDC/CI):** DisplayPort, USB-C ve Apple Silicon dahili HDMI üzerinden harici monitörün fiziksel parlaklığını kontrol eder.
- **İmleci takip eden `F1` / `F2` tuşları + üst OSD:** İmleç hangi ekrandaysa o ekranın parlaklığını değiştirir; üstte monitör adı, `%` ve `nit` değerini gösterir.
- **Çözünürlük, HiDPI, Yenileme Hızı (Hz), Ekran Çentiği, Döndürme, Yansıtma ve Ana Ekran** yönetimi.
- **XDR Parlaklık Artışı (1600 nit):** İhtiyaç olduğunda tek tıkla açılan Metal Overlay XDR boost (kapalıyken ek kaynak tüketmez).
- **Yeni Özellik Talepleri:** Günlük kullanımda faydalı olabilecek yeni özellik fikirleriniz veya talepleriniz olursa **Issues** bölümünden yazabilirsiniz; talep geldikçe yeni özelliklerle güncellemeye devam edeceğiz.

## License

[MIT License](LICENSE)
