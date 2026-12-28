import ApplicationServices
import Cocoa

/// The Option + Tab window switcher: hold Option, press Tab to step through every open window, release Option to
/// switch. Works like Alt + Tab on Windows.
///
/// Keys are read by an event tap on its own thread, so typing anywhere on the Mac never waits on PeekDock's main
/// thread. The tap only decides whether a key belongs to the switcher; everything else happens on the main thread
/// in the order the keys arrived.
final class WindowSwitcher {
    static let enabledKey = "windowSwitcherEnabled"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    private enum Action {
        case begin(backward: Bool)
        case next, previous, up, down
        case commit, cancel
    }

    private enum Key {
        static let tab: Int64 = 48
        static let escape: Int64 = 53
        static let returnKey: Int64 = 36
        static let enter: Int64 = 76
        static let space: Int64 = 49
        static let left: Int64 = 123
        static let right: Int64 = 124
        static let down: Int64 = 125
        static let up: Int64 = 126
    }

    // Shared between the tap thread and the main thread.
    private let lock = NSLock()
    private var tap: CFMachPort?
    private var tapEnabled = WindowSwitcher.isEnabled
    private var tapSessionOpen = false

    // Main thread only.
    private let model = SwitcherModel()
    private var panel: SwitcherPanel?
    private var sessionOpen = false
    private var generation = 0
    private var releaseTimer: Timer?
    private var clickMonitor: Any?
    private let workQueue = DispatchQueue(label: "in.developerpritam.peekdock.switcher.work", qos: .userInitiated, attributes: .concurrent)
    private let focusQueue = DispatchQueue(label: "in.developerpritam.peekdock.switcher.focus", qos: .userInteractive)

    init() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsChanged), name: UserDefaults.didChangeNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appActivated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil
        )
        let thread = Thread { [unowned self] in runTap() }
        thread.name = "PeekDock key tap"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    // MARK: - Setting

    @objc private func settingsChanged() {
        let enabled = Self.isEnabled
        lock.lock()
        let changed = tapEnabled != enabled
        tapEnabled = enabled
        let port = tap
        lock.unlock()
        guard changed else { return }
        if let port { CGEvent.tapEnable(tap: port, enable: enabled) }
        if !enabled { DispatchQueue.main.async { [weak self] in self?.cancel() } }
    }

    // MARK: - Key tap (its own thread)

    private func runTap() {
        // The tap needs the Accessibility permission. Until it is granted, look again every two seconds.
        while true {
            if AXIsProcessTrusted(), let port = makeTap() {
                lock.lock()
                tap = port
                let enabled = tapEnabled
                lock.unlock()
                CGEvent.tapEnable(tap: port, enable: enabled)
                let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
                CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
                CFRunLoopRun()
                return
            }
            Thread.sleep(forTimeInterval: 2)
        }
    }

    private func makeTap() -> CFMachPort? {
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
        return CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let switcher = Unmanaged<WindowSwitcher>.fromOpaque(context).takeUnretainedValue()
                return switcher.handleKey(type: type, event: event) ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )
    }

    /// Returns true when the key belongs to the switcher and must not reach the app in front.
    private func handleKey(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock()
            let port = tap
            let enabled = tapEnabled
            lock.unlock()
            if let port, enabled { CGEvent.tapEnable(tap: port, enable: true) }
            return false
        }

        lock.lock(); defer { lock.unlock() }
        guard tapEnabled else { return false }
        let flags = event.flags

        switch type {
        case .keyDown:
            let key = event.getIntegerValueField(.keyboardEventKeycode)
            let shift = flags.contains(.maskShift)
            if !tapSessionOpen {
                guard key == Key.tab, flags.contains(.maskAlternate),
                      !flags.contains(.maskCommand), !flags.contains(.maskControl) else { return false }
                tapSessionOpen = true
                post(.begin(backward: shift))
                return true
            }
            switch key {
            case Key.tab: post(shift ? .previous : .next)
            case Key.right: post(.next)
            case Key.left: post(.previous)
            case Key.down: post(.down)
            case Key.up: post(.up)
            case Key.returnKey, Key.enter, Key.space:
                tapSessionOpen = false
                post(.commit)
            case Key.escape:
                tapSessionOpen = false
                post(.cancel)
            default: break
            }
            return true

        case .keyUp:
            return tapSessionOpen

        case .flagsChanged:
            if tapSessionOpen, !flags.contains(.maskAlternate) {
                tapSessionOpen = false
                post(.commit)
            }
            return false

        default:
            return false
        }
    }

    private func post(_ action: Action) {
        DispatchQueue.main.async { [weak self] in self?.perform(action) }
    }

    private func closeTapSession() {
        lock.lock()
        tapSessionOpen = false
        lock.unlock()
    }

    // MARK: - Session (main thread)

    private func perform(_ action: Action) {
        switch action {
        case .begin(let backward): begin(backward: backward)
        case .next: move(by: 1, wrap: true)
        case .previous: move(by: -1, wrap: true)
        case .down: move(by: model.layout.columns, wrap: false)
        case .up: move(by: -model.layout.columns, wrap: false)
        case .commit: commit()
        case .cancel: cancel()
        }
    }

    private func begin(backward: Bool) {
        guard !sessionOpen else {
            move(by: backward ? -1 : 1, wrap: true)
            return
        }
        PreviewPanelCoordinator.shared?.hidePanel()

        let windows = SwitcherWindowList.current()
        guard !windows.isEmpty, let screen = NSScreen.main ?? NSScreen.screens.first else {
            closeTapSession()
            return
        }

        generation += 1
        let session = generation
        sessionOpen = true

        // Start on the window used just before this one, as Alt + Tab does. When nothing in the list is in front
        // (the desktop is focused), the first window is already the one to go to.
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        var index = windows.count > 1 && windows[0].place == .onScreen && windows[0].pid == frontPID ? 1 : 0
        if backward { index = windows.count - 1 }

        let ids = windows.map(\.id)
        model.layout = SwitcherLayout(count: windows.count, available: screen.visibleFrame.size)
        model.images = ThumbnailStore.shared.cached(for: ids)
        model.windows = windows
        model.selectedID = windows[index].id

        // A quick tap switches without the grid flashing up; holding Option shows it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self, self.sessionOpen, self.generation == session else { return }
            self.showPanel(on: screen)
        }

        watchForRelease()
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.cancel()
        }

        ThumbnailStore.shared.refresh(ids) { [weak self] id, image in
            guard let self, self.sessionOpen, self.generation == session else { return }
            self.model.images[id] = image
        }

        if windows.contains(where: { !$0.confirmed }) {
            workQueue.async { [weak self] in
                let result = SwitcherWindowList.confirmOtherSpaces(windows)
                DispatchQueue.main.async {
                    guard let self, self.sessionOpen, self.generation == session else { return }
                    self.apply(confirmed: result.confirmed, rejected: result.rejected, screen: screen)
                }
            }
        }
    }

    /// Other-Space entries that Accessibility confirmed get their element; the ones it rejected leave the grid.
    private func apply(confirmed: [CGWindowID: AXUIElement], rejected: Set<CGWindowID>, screen: NSScreen) {
        var windows = model.windows
        for i in windows.indices {
            if let element = confirmed[windows[i].id] {
                windows[i].axElement = element
                windows[i].confirmed = true
            }
        }
        guard !rejected.isEmpty else {
            model.windows = windows
            return
        }
        let oldIndex = windows.firstIndex { $0.id == model.selectedID } ?? 0
        windows.removeAll { rejected.contains($0.id) }
        guard !windows.isEmpty else {
            cancel()
            return
        }
        model.windows = windows
        if !windows.contains(where: { $0.id == model.selectedID }) {
            model.selectedID = windows[min(oldIndex, windows.count - 1)].id
        }
        model.layout = SwitcherLayout(count: windows.count, available: screen.visibleFrame.size)
        if panel?.isVisible == true { panel?.show(size: model.layout.panel, on: screen) }
    }

    private func move(by delta: Int, wrap: Bool) {
        guard sessionOpen, !model.windows.isEmpty else { return }
        let count = model.windows.count
        let current = model.windows.firstIndex { $0.id == model.selectedID } ?? 0
        var target = current + delta
        if wrap {
            target = ((target % count) + count) % count
        } else if target < 0 {
            return
        } else if target >= count {
            // Down from the row above a shorter last row lands on its last window.
            let columns = max(model.layout.columns, 1)
            guard current / columns < (count - 1) / columns else { return }
            target = count - 1
        }
        model.selectedID = model.windows[target].id
    }

    private func commit(_ picked: SwitcherWindow? = nil) {
        guard sessionOpen else { return }
        let target = picked ?? model.windows.first { $0.id == model.selectedID }
        endSession()
        guard let target else { return }
        WindowRecency.shared.touch(target.id)
        focusQueue.async { WindowFocus.focus(target) }
    }

    private func cancel() {
        guard sessionOpen else { return }
        endSession()
    }

    private func endSession() {
        sessionOpen = false
        generation += 1
        closeTapSession()
        releaseTimer?.invalidate()
        releaseTimer = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        panel?.orderOut(nil)
        model.windows = []
        model.images = [:]
        model.selectedID = nil
    }

    private func showPanel(on screen: NSScreen) {
        if panel == nil {
            panel = SwitcherPanel(model: model) { [weak self] window in self?.commit(window) }
        }
        panel?.show(size: model.layout.panel, on: screen)
    }

    /// The tap reports Option being released. This is the safety net for a release it never sees (the tap paused by
    /// a password field, or switched off by the system): without it the grid would stay up.
    private func watchForRelease() {
        releaseTimer?.invalidate()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self, self.sessionOpen else { return }
            if !CGEventSource.flagsState(.combinedSessionState).contains(.maskAlternate) { self.commit() }
        }
        RunLoop.main.add(timer, forMode: .common)
        releaseTimer = timer
    }

    // MARK: - Recency

    @objc private func appActivated(_ note: Notification) {
        guard Self.isEnabled,
              let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        let pid = app.processIdentifier
        workQueue.asyncAfter(deadline: .now() + 0.15) {
            if let id = SwitcherWindowList.focusedWindowID(pid: pid) { WindowRecency.shared.touch(id) }
        }
    }
}
