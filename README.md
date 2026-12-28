# PeekDock

**Instant window previews from your macOS Dock.**

Hover any app icon in the Dock and a floating panel appears showing live thumbnails of every open window for that app. Click a thumbnail to switch to it — just like Windows taskbar previews, but on macOS.

![PeekDock preview](docs/assets/icon.png)

> **Download** → [peekdock.developerpritam.in](https://peekdock.developerpritam.in)

---

## Features

- **Dock previews** — point at an app's Dock icon and a panel shows a live thumbnail of each of its windows. Click one to bring that exact window to the front.
- **Option + Tab window switcher** — hold ⌥ Option and press Tab to go through every open window, like Alt + Tab on Windows. Release Option to switch. It includes minimized windows, hidden apps and windows on other Spaces, and can be turned off in Preferences.
- **Close, minimize or full-screen** a window from its thumbnail.
- **Minimized windows** appear in the preview, marked "Minimized" (both optional).
- **Update check** — PeekDock looks for a new release once a day and installs it from Preferences. Can be turned off.
- **Quiet** — driven by Accessibility events, not mouse polling. No telemetry, no account; the only request it makes is the update check to GitHub.

---

## Requirements

- macOS 14 Sonoma or later
- Apple Silicon or Intel Mac

---

## Permissions

PeekDock needs exactly two permissions:

| Permission | Why |
|---|---|
| **Accessibility** | Sees which Dock icon the pointer is over, brings a window forward, and reads Option + Tab. |
| **Screen Recording** | Captures live thumbnail images of each window using Apple's ScreenCaptureKit. Frames are rendered in-memory and never saved or transmitted. |

The app guides you through granting both on first launch.

---

## Installation (pre-built)

1. Download `PeekDock.zip` from [peekdock.developerpritam.in](https://peekdock.developerpritam.in) or the [Releases](../../releases) page.
2. Unzip and drag **PeekDock.app** to `/Applications`.
3. Open it. macOS blocks the first launch of an app from outside the App Store: go to **System Settings → Privacy & Security** and click **Open Anyway**.
4. Grant Accessibility and Screen Recording when prompted.
5. Point at any Dock icon, or hold Option and press Tab.

Opening PeekDock again (Spotlight, Launchpad or Finder) shows its Settings window. To uninstall: quit it from Settings → Preferences, then move `PeekDock.app` to the Trash.

After an update, macOS may ask for the two permissions again: switch PeekDock off and on in System Settings.

---

## Building from source

**Prerequisites:** Xcode 15+, [xcodegen](https://github.com/yonaskolb/XcodeGen)

```bash
# Install xcodegen if needed
brew install xcodegen

# Clone and build
git clone https://github.com/developer-pritam/peek-dock.git
cd peek-dock
xcodegen generate
open PeekDock.xcodeproj
```

Build and run from Xcode (⌘R). Grant permissions when prompted.

### Release build (unsigned zip)

```bash
./scripts/build-release.sh
# Output: dist/PeekDock-<version>.zip and dist/PeekDock.zip
```

### Regenerate app icon

```bash
swift scripts/generate-icon.swift                 # writes the app icon set and the website icons
swift scripts/generate-icon.swift --sheet out.png # the three designs side by side
```

---

## Project structure

```
PeekDock/
├── WindowManager/                    # All Swift source (folder name is historical)
│   ├── App/
│   │   ├── AppDelegate.swift         # App entry, wires all services, status bar
│   │   └── main.swift                # NSApplication setup
│   ├── Utilities/
│   │   ├── DockObserver.swift        # AXObserver on Dock process — hover detection
│   │   ├── DockUtils.swift           # CoreDock orientation (bottom/left/right)
│   │   ├── Updater.swift             # Update check against GitHub releases, in-place install
│   │   └── PrivateApis.swift         # CGS, SkyLight, CoreDock private API declarations
│   ├── WindowManagement/
│   │   ├── WindowInfo.swift          # Window model + bringToFront()
│   │   └── WindowUtil.swift          # SCK enumeration, thumbnail capture, cache
│   ├── Switcher/
│   │   ├── WindowSwitcher.swift      # Option + Tab: key tap, session, selection
│   │   ├── SwitcherWindowList.swift  # Every open window, most recently used first
│   │   └── SwitcherPanel.swift       # The grid, its layout and thumbnails
│   ├── Views/
│   │   ├── PreviewPanelCoordinator.swift  # NSPanel lifecycle + positioning
│   │   ├── PreviewContentView.swift       # Grid layout of thumbnails
│   │   ├── ThumbnailView.swift            # Single thumbnail cell
│   │   └── WelcomeWindow.swift            # Settings window: permissions, preferences, how to use
│   ├── Extensions/
│   │   └── AXUIElement+Helpers.swift      # AX attribute wrappers
│   └── Assets.xcassets/
├── docs/                             # GitHub Pages website
├── scripts/
│   ├── build-release.sh              # Clean release build → zip
│   └── generate-icon.swift           # Draws the app icon and the website icons
└── project.yml                       # XcodeGen spec
```

---

## How it works (technical)

**Hover detection** — `DockObserver` attaches an `AXObserver` to the Dock process and subscribes to `kAXSelectedChildrenChangedNotification` on the Dock's list element. When the notification fires, it reads `kAXSelectedChildrenAttribute` to find the hovered item, filters for `AXApplicationDockItem` subrole, then resolves the app bundle URL to an `NSRunningApplication`.

**Window enumeration** — `WindowUtil` calls `SCShareableContent.excludingDesktopWindows` to find on-screen windows, and supplements with a brute-force AX token scan (iterating AX element IDs with a known magic value) to find minimized and off-screen windows.

**Thumbnails** — `SCScreenshotManager.captureImage(contentFilter:configuration:)` captures each window using `SCContentFilter(desktopIndependentWindow:)`. A CGS private API (`CGSHWCaptureWindowList`) is used as a fallback.

**Focusing** — `WindowInfo.bringToFront()` chains: Carbon `GetProcessForPID` → SkyLight `_SLPSSetFrontProcessWithOptions` (loaded via `dlopen`) → `kAXRaiseAction` → `kAXMainWindowAttribute`, with up to 3 retries.

**Panel** — An `NSPanel` with `.nonactivatingPanel | .fullSizeContentView | .borderless` style, at `.statusBar` window level, hosts the SwiftUI grid via `NSHostingView`. It appears without stealing focus from the frontmost app.

---

## Acknowledgements

Inspired by [DockDoor](https://github.com/ejbills/DockDoor) by ejbills and [AltTab](https://github.com/lwouis/alt-tab-macos) by lwouis — both excellent open-source macOS utilities whose public code was studied as reference for private API patterns.

---

## License

MIT License — see [LICENSE](LICENSE) for details.

---

Built by [Pritam](https://developerpritam.in) · [Buy me a coffee](https://developerpritam.in/donate)
