import SwiftUI
import ApplicationServices
import ServiceManagement

extension Notification.Name {
    static let peekDockStatusBarVisibilityChanged = Notification.Name("PeekDockStatusBarVisibilityChanged")
}

private let kWebsiteURL  = URL(string: "https://peekdock.developerpritam.in")!
private let kGitHubURL   = URL(string: "https://github.com/\(Updater.repo)")!
private let kDonationURL = URL(string: "https://developerpritam.in/donate")!

// MARK: - Window Controller

final class WelcomeWindowController: NSWindowController, NSWindowDelegate {

    convenience init() {
        let window = NSWindow(
            // Tall enough to show every preference without scrolling, when the screen allows it.
            contentRect: NSRect(x: 0, y: 0, width: WelcomeView.width,
                                height: min(840, (NSScreen.main?.visibleFrame.height ?? 800) - 60)),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "PeekDock Settings"
        window.titleVisibility = .hidden   // the header below already says PeekDock
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: WelcomeView.width, height: 460)
        window.maxSize = NSSize(width: WelcomeView.width, height: 1200)
        window.center()
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: WelcomeView(updater: Updater.shared) { [weak window] in window?.close() })
        self.init(window: window)
        window.delegate = self
    }

    func show() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

// MARK: - Tabs

enum SettingsTab: String, Hashable {
    case getStarted  = "Get Started"
    case preferences = "Preferences"
    case howToUse    = "How to Use"
}

// MARK: - Root View

struct WelcomeView: View {
    static let width: CGFloat = 480

    @ObservedObject var updater: Updater
    /// Only for rendering the window in a fixed state (tests, screenshots); nil in the app.
    var fixedTab: SettingsTab?
    let close: () -> Void

    @State private var selectedTab: SettingsTab = .getStarted
    @State private var accessibilityGranted   = false
    @State private var screenRecordingGranted = false
    @State private var launchAtLogin = (SMAppService.mainApp.status == .enabled)

    @AppStorage("hideStatusBarIcon")    private var hideStatusBarIcon:    Bool   = false
    @AppStorage("showPreviewHeader")    private var showPreviewHeader:    Bool   = true
    @AppStorage("showMinimizedWindows") private var showMinimizedWindows: Bool   = true
    @AppStorage("showMinimizedBadge")   private var showMinimizedBadge:   Bool   = true
    @AppStorage("thumbnailScale")       private var thumbnailScale:       Double = 1.0
    @AppStorage(WindowSwitcher.enabledKey) private var windowSwitcherEnabled: Bool = true
    @AppStorage(Updater.autoCheckKey)      private var autoCheckUpdates:      Bool = true

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    init(updater: Updater, fixedTab: SettingsTab? = nil, close: @escaping () -> Void) {
        self.updater = updater
        self.fixedTab = fixedTab
        self.close = close
    }

    private var allPermissionsGranted: Bool {
        accessibilityGranted && screenRecordingGranted
    }

    /// Permissions come first until both are granted; after that the tab makes way for How to Use.
    private var availableTabs: [SettingsTab] {
        if let fixedTab { return fixedTab == .getStarted ? [.getStarted, .preferences] : [.preferences, .howToUse] }
        return allPermissionsGranted ? [.preferences, .howToUse] : [.getStarted, .preferences]
    }

    private var shownTab: SettingsTab { fixedTab ?? selectedTab }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Picker("", selection: fixedTab == nil ? $selectedTab : .constant(shownTab)) {
                ForEach(availableTabs, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            Divider()
            ScrollView(.vertical, showsIndicators: false) {
                Group {
                    switch shownTab {
                    case .getStarted:  getStarted
                    case .preferences: preferences
                    case .howToUse:    howToUse
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer
        }
        .frame(width: Self.width)
        .frame(maxHeight: .infinity)
        .onAppear { refreshPermissions() }
        .onReceive(timer) { _ in refreshPermissions() }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("PeekDock").font(.title3).fontWeight(.semibold)
                    Text("v\(updater.currentVersion)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.12), in: Capsule())
                }
                Text("Window previews from the Dock, and Option + Tab")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    // MARK: - Get Started

    private var getStarted: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionLabel("Permissions")
            PermissionRow(
                icon: "accessibility",
                title: "Accessibility",
                description: "Lets PeekDock see which Dock icon the pointer is over, bring a window forward, and read Option + Tab.",
                isGranted: accessibilityGranted,
                settingsURL: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
            )
            rowDivider
            PermissionRow(
                icon: "record.circle",
                title: "Screen Recording",
                description: "Takes the picture of each window for its thumbnail. Pictures stay in memory and never leave your Mac.",
                isGranted: screenRecordingGranted,
                settingsURL: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
            )
            Text("Already switched on in System Settings? Switch PeekDock off and on again there. macOS asks again after every update.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
            sectionLabel("How to Use")
            quickStart
        }
    }

    // MARK: - Preferences

    private var preferences: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionLabel("Dock Previews")
            SettingRow(icon: "square.resize", title: "Thumbnail size", description: sizeLabel) {
                Slider(value: $thumbnailScale, in: 0.75...1.5, step: 0.25)
                    .labelsHidden()
                    .frame(width: 130)
            }
            rowDivider
            SettingRow(icon: "textformat", title: "Show the app name",
                       description: "Its name and window count above the thumbnails.") {
                Toggle("", isOn: $showPreviewHeader).toggleStyle(.switch).labelsHidden()
            }
            rowDivider
            SettingRow(icon: "minus.square", title: "Show minimized windows",
                       description: "Windows in the Dock appear in the preview too.") {
                Toggle("", isOn: $showMinimizedWindows).toggleStyle(.switch).labelsHidden()
            }
            if showMinimizedWindows {
                rowDivider
                SettingRow(icon: "tag", title: "Label minimized windows",
                           description: "Marks their thumbnails \u{201C}Minimized\u{201D}.") {
                    Toggle("", isOn: $showMinimizedBadge).toggleStyle(.switch).labelsHidden()
                }
            }

            sectionLabel("Window Switcher")
            SettingRow(icon: "rectangle.stack", title: "Switch windows with \u{2325} Tab",
                       description: "Hold Option and press Tab to go through every window.") {
                Toggle("", isOn: $windowSwitcherEnabled).toggleStyle(.switch).labelsHidden()
            }

            sectionLabel("System")
            SettingRow(icon: "power", title: "Launch at login",
                       description: "Start PeekDock when you log in.") {
                Toggle("", isOn: $launchAtLogin).toggleStyle(.switch).labelsHidden()
                    .onChange(of: launchAtLogin) { _, enabled in
                        do {
                            if enabled { try SMAppService.mainApp.register() }
                            else       { try SMAppService.mainApp.unregister() }
                        } catch {
                            launchAtLogin = (SMAppService.mainApp.status == .enabled)
                        }
                    }
            }
            rowDivider
            SettingRow(icon: "menubar.rectangle", title: "Hide menu bar icon",
                       description: "Open PeekDock from Spotlight to get back here.") {
                Toggle("", isOn: $hideStatusBarIcon).toggleStyle(.switch).labelsHidden()
                    .onChange(of: hideStatusBarIcon) {
                        NotificationCenter.default.post(name: .peekDockStatusBarVisibilityChanged, object: nil)
                    }
            }

            sectionLabel("Updates")
            SettingRow(icon: "clock.arrow.circlepath", title: "Check automatically",
                       description: "Looks for a new version once a day.") {
                Toggle("", isOn: $autoCheckUpdates).toggleStyle(.switch).labelsHidden()
            }
            rowDivider
            SettingRow(icon: "arrow.down.circle", title: "PeekDock \(updater.currentVersion)", description: updateStatus) {
                if let release = updater.availableRelease {
                    Button("Install \(release.version)") { Task { await updater.install(release) } }
                        .buttonStyle(.borderedProminent)
                } else if updater.state == .checking || updater.state == .installing {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Check Now") { Task { await updater.check() } }
                }
            }

            sectionLabel("PeekDock")
            SettingRow(icon: "xmark.circle", title: "Quit PeekDock",
                       description: "Stops the previews and the window switcher.") {
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
    }

    private var sizeLabel: String {
        switch thumbnailScale {
        case ..<0.875: return "Small"
        case ..<1.125: return "Medium"
        case ..<1.375: return "Large"
        default:       return "Extra large"
        }
    }

    private var updateStatus: String {
        switch updater.state {
        case .idle: "Updates come from the GitHub releases page."
        case .checking: "Checking…"
        case .upToDate: "You have the latest version."
        case .available(let release): "Version \(release.version) is available. macOS asks for the two permissions again after an update."
        case .installing: "Installing…"
        case .failed(let message): "Couldn't update: \(message)"
        }
    }

    // MARK: - How to Use

    private var howToUse: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionLabel("Dock Previews")
            quickStart

            sectionLabel("Window Buttons")
            VStack(alignment: .leading, spacing: 14) {
                StepRow(symbol: "xmark", title: "Close",
                        text: "Point at a thumbnail and its three buttons appear. Red closes the window.")
                StepRow(symbol: "minus", title: "Minimize",
                        text: "Yellow sends the window to the Dock.")
                StepRow(symbol: "arrow.up.left.and.arrow.down.right", title: "Full screen",
                        text: "Green turns full screen on or off for that window.")
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 8)

            sectionLabel("Window Switcher")
            VStack(alignment: .leading, spacing: 14) {
                StepRow(symbol: "option", title: "Open",
                        text: "Hold \u{2325} Option and press Tab. Every open window appears, the last one you used first.")
                StepRow(symbol: "arrow.left.arrow.right", title: "Move",
                        text: "Keep Option held. Tab goes forward, Shift + Tab goes back, and the arrow keys work too.")
                StepRow(symbol: "arrow.up.right.square", title: "Switch",
                        text: "Release Option to bring the selected window to the front. Esc cancels.")
            }
            .padding(.horizontal, 24)
        }
    }

    private var quickStart: some View {
        VStack(alignment: .leading, spacing: 14) {
            StepRow(number: 1, title: "Point at a Dock icon",
                    text: "Any app with open windows, without clicking.")
            StepRow(number: 2, title: "See its windows",
                    text: "A panel shows a live thumbnail of every window the app has open.")
            StepRow(number: 3, title: "Click the one you want",
                    text: "That exact window comes to the front.")
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 8) {
            Button { NSWorkspace.shared.open(kDonationURL) } label: { Label("Buy Me a Coffee", systemImage: "cup.and.saucer") }
            Button { NSWorkspace.shared.open(kWebsiteURL) } label: { Label("Website", systemImage: "globe") }
            Button("GitHub") { NSWorkspace.shared.open(kGitHubURL) }
            Spacer()
            if !allPermissionsGranted && fixedTab != .preferences && fixedTab != .howToUse {
                Text("Permissions needed")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Button("Done") { close() }
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    // MARK: - Helpers

    private var rowDivider: some View { Divider().padding(.leading, 70) }

    private func sectionLabel(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .tracking(0.8)
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 4)
    }

    private func refreshPermissions() {
        let wasAllGranted = allPermissionsGranted
        accessibilityGranted   = AXIsProcessTrusted()
        screenRecordingGranted = CGPreflightScreenCaptureAccess()

        // Move on from Get Started the moment both permissions are in.
        if allPermissionsGranted && !wasAllGranted { selectedTab = .preferences }
        if !availableTabs.contains(selectedTab) { selectedTab = availableTabs[0] }
    }
}

// MARK: - Rows

/// Icon, title and a one-line explanation on the left; the control on the right.
private struct SettingRow<Control: View>: View {
    let icon: String
    let title: String
    let description: String
    @ViewBuilder let control: () -> Control

    var body: some View {
        HStack(spacing: 12) {
            IconTile(symbol: icon)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(description)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            control()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 7)
    }
}

private struct PermissionRow: View {
    let icon: String
    let title: String
    let description: String
    let isGranted: Bool
    let settingsURL: URL

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            IconTile(symbol: icon)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Circle().fill(isGranted ? Color.green : Color.orange).frame(width: 7, height: 7)
                    Text(isGranted ? "Granted" : "Needed")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Text(description)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if !isGranted {
                Button("Open Settings") { NSWorkspace.shared.open(settingsURL) }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
    }
}

private struct IconTile: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 34, height: 34)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.06)))
    }
}

private struct StepRow: View {
    var number: Int?
    var symbol: String?
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(Color.primary.opacity(0.06)).frame(width: 28, height: 28)
                if let number {
                    Text("\(number)").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
                } else if let symbol {
                    Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(text)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
