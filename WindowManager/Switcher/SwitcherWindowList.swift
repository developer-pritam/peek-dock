import ApplicationServices
import Cocoa

// MARK: - Model

/// One entry in the Option + Tab switcher.
struct SwitcherWindow: Identifiable {
    enum Place {
        case onScreen     // visible on a current Space
        case otherSpace   // on another Space (including full-screen apps)
        case hidden       // its app is hidden (⌘H)
        case minimized    // in the Dock
    }

    let id: CGWindowID
    let pid: pid_t
    let app: NSRunningApplication
    var title: String
    var axElement: AXUIElement?
    var place: Place
    /// Other-Space entries come from the window server alone until Accessibility confirms them.
    var confirmed: Bool
}

// MARK: - Recency

/// When each window was last brought forward, as far as PeekDock saw it (its own switches and app activations).
/// The window server gives the order of windows on the current Space; this orders the ones it can't see.
final class WindowRecency {
    static let shared = WindowRecency()

    private var stamps: [CGWindowID: UInt64] = [:]
    private var counter: UInt64 = 0
    private let lock = NSLock()

    func touch(_ id: CGWindowID) {
        lock.lock(); defer { lock.unlock() }
        counter += 1
        stamps[id] = counter
        if stamps.count > 400 {
            let cutoff = counter - 200
            stamps = stamps.filter { $0.value > cutoff }
        }
    }

    func stamp(_ id: CGWindowID) -> UInt64 {
        lock.lock(); defer { lock.unlock() }
        return stamps[id] ?? 0
    }
}

// MARK: - Enumeration

enum SwitcherWindowList {
    private struct AXWindow {
        let id: CGWindowID
        let element: AXUIElement
        let title: String?
        let subrole: String?
        let minimized: Bool
    }

    private struct AXApp {
        let answered: Bool
        let windows: [AXWindow]
    }

    private struct CGWin {
        let id: CGWindowID
        let pid: pid_t
        let layer: Int
        let size: CGSize
        let alpha: Double
        let name: String?
    }

    /// An app that takes longer than this to answer is skipped, so one frozen app can't hold the switcher back.
    private static let axTimeout: Float = 0.15

    /// Every window the switcher offers, most recently used first: windows on the current Space in front-to-back
    /// order, then windows on other Spaces, in hidden apps and in the Dock by when they were last used.
    /// Runs its Accessibility queries in parallel and returns within a few milliseconds when every app answers.
    static func current() -> [SwitcherWindow] {
        let me = ProcessInfo.processInfo.processIdentifier
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != me
        }
        guard !apps.isEmpty else { return [] }
        let pids = apps.map(\.processIdentifier)
        var appByPid: [pid_t: NSRunningApplication] = [:]
        for app in apps { appByPid[app.processIdentifier] = app }

        // Accessibility: each app's windows on the current Space, plus its minimized ones.
        var answers = [AXApp](repeating: AXApp(answered: false, windows: []), count: pids.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: pids.count) { i in
            let answer = axWindows(pid: pids[i])
            lock.lock(); answers[i] = answer; lock.unlock()
        }
        var axByPid: [pid_t: AXApp] = [:]
        for (i, pid) in pids.enumerated() { axByPid[pid] = answers[i] }

        let onScreen = cgWindows([.optionOnScreenOnly, .excludeDesktopElements])
        let all = cgWindows([.optionAll, .excludeDesktopElements])
        var cgByID: [CGWindowID: CGWin] = [:]
        for w in all { cgByID[w.id] = w }

        var result: [SwitcherWindow] = []
        var seen = Set<CGWindowID>()

        // 1. On the current Space, front to back.
        for w in onScreen where w.layer == 0 && w.alpha > 0.01 && w.size.width >= 120 && w.size.height >= 100 {
            guard let app = appByPid[w.pid], !seen.contains(w.id) else { continue }
            let ax = axByPid[w.pid]
            let axWindow = ax?.windows.first { $0.id == w.id }
            if let axWindow {
                guard isSwitchable(subrole: axWindow.subrole, size: w.size) else { continue }
            } else if ax?.answered == true, !(ax?.windows.isEmpty ?? true) {
                // The app listed its windows and this isn't one of them: a popover, an overlay, a tooltip.
                continue
            } else {
                // The app gave nothing to check against: go by what the window server says.
                guard !(w.name ?? "").isEmpty, w.size.width >= 300, w.size.height >= 200 else { continue }
            }
            seen.insert(w.id)
            result.append(SwitcherWindow(
                id: w.id, pid: w.pid, app: app,
                title: displayTitle(axWindow?.title, w.name, app),
                axElement: axWindow?.element, place: .onScreen, confirmed: true
            ))
        }

        // 2. Known to Accessibility but not on screen: minimized, or the app is hidden.
        var rest: [SwitcherWindow] = []
        for app in apps {
            guard let ax = axByPid[app.processIdentifier] else { continue }
            for w in ax.windows where !seen.contains(w.id) {
                let size = cgByID[w.id]?.size ?? CGSize(width: 400, height: 300)
                guard isSwitchable(subrole: w.subrole, size: size) else { continue }
                let place: SwitcherWindow.Place
                if w.minimized { place = .minimized } else if app.isHidden { place = .hidden } else { continue }
                seen.insert(w.id)
                rest.append(SwitcherWindow(
                    id: w.id, pid: app.processIdentifier, app: app,
                    title: displayTitle(w.title, cgByID[w.id]?.name, app),
                    axElement: w.element, place: place, confirmed: true
                ))
            }
        }

        // 3. On another Space. Accessibility doesn't list these, so they come from the window server and are
        //    confirmed afterwards (confirmOtherSpaces).
        let currentSpaces = currentSpaceIDs()
        for w in all where w.layer == 0 && w.alpha > 0.01 && w.size.width >= 200 && w.size.height >= 150 {
            guard let app = appByPid[w.pid], !seen.contains(w.id), !app.isHidden, !(w.name ?? "").isEmpty else { continue }
            let spaces = spaceIDs(of: w.id)
            guard !spaces.isEmpty, currentSpaces.isEmpty || spaces.isDisjoint(with: currentSpaces) else { continue }
            seen.insert(w.id)
            rest.append(SwitcherWindow(
                id: w.id, pid: w.pid, app: app,
                title: displayTitle(nil, w.name, app),
                axElement: nil, place: .otherSpace, confirmed: false
            ))
        }

        return merge(onScreen: result, rest: rest)
    }

    /// One list, most recently used first. The windows on screen keep their front-to-back order, which is exact.
    /// A window that isn't on screen goes in ahead of the on-screen windows it was used after, so a full-screen app
    /// you just left is the first stop, as the previous window is with Alt + Tab. The window in front stays first.
    private static func merge(onScreen: [SwitcherWindow], rest: [SwitcherWindow]) -> [SwitcherWindow] {
        let recency = WindowRecency.shared
        let away = rest.enumerated().sorted { a, b in
            let (sa, sb) = (recency.stamp(a.element.id), recency.stamp(b.element.id))
            return sa != sb ? sa > sb : a.offset < b.offset
        }.map(\.element)
        guard !onScreen.isEmpty else { return away }

        // A window is at least as recent as every window behind it, whatever was recorded for it.
        var floor = [UInt64](repeating: 0, count: onScreen.count)
        var newest: UInt64 = 0
        for i in onScreen.indices.reversed() {
            newest = max(newest, recency.stamp(onScreen[i].id))
            floor[i] = newest
        }

        var merged = [onScreen[0]]
        var next = 0
        for i in onScreen.indices.dropFirst() {
            while next < away.count, recency.stamp(away[next].id) > floor[i] {
                merged.append(away[next])
                next += 1
            }
            merged.append(onScreen[i])
        }
        merged.append(contentsOf: away[next...])
        return merged
    }

    /// The window an app has focused, for the recency record.
    static func focusedWindowID(pid: pid_t) -> CGWindowID? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        var id = CGWindowID(0)
        // swiftlint:disable:next force_cast
        return _AXUIElementGetWindow(value as! AXUIElement, &id) == .success && id != 0 ? id : nil
    }

    // MARK: - Other Spaces

    /// Checks the unconfirmed other-Space entries against Accessibility. Returns the element of each one that is a
    /// real window, and the ids that are not. An app whose windows can't be read is left alone.
    static func confirmOtherSpaces(_ windows: [SwitcherWindow]) -> (confirmed: [CGWindowID: AXUIElement], rejected: Set<CGWindowID>) {
        var confirmed: [CGWindowID: AXUIElement] = [:]
        var rejected = Set<CGWindowID>()
        let pending = windows.filter { !$0.confirmed }
        for pid in Set(pending.map(\.pid)) {
            let found = windowsByToken(pid: pid)
            guard !found.isEmpty else { continue }
            for w in pending where w.pid == pid {
                if let element = found[w.id] { confirmed[w.id] = element } else { rejected.insert(w.id) }
            }
        }
        return (confirmed, rejected)
    }

    /// An app's windows on every Space, found by asking for its Accessibility elements one id at a time (the
    /// windows attribute only lists the current Space). Gives up on an app that stops answering.
    static func windowsByToken(pid: pid_t, limit: Int = 1000) -> [CGWindowID: AXUIElement] {
        var token = Data(count: 20)
        token.replaceSubrange(0 ..< 4, with: withUnsafeBytes(of: pid) { Data($0) })
        token.replaceSubrange(4 ..< 8, with: withUnsafeBytes(of: Int32(0)) { Data($0) })
        token.replaceSubrange(8 ..< 12, with: withUnsafeBytes(of: Int32(0x636F_636F)) { Data($0) })

        var found: [CGWindowID: AXUIElement] = [:]
        var timeouts = 0
        for axID: AXUIElementID in 0 ..< AXUIElementID(limit) {
            token.replaceSubrange(12 ..< 20, with: withUnsafeBytes(of: axID) { Data($0) })
            guard let element = _AXUIElementCreateWithRemoteToken(token as CFData)?.takeRetainedValue() else { continue }
            AXUIElementSetMessagingTimeout(element, 0.1)
            let started = CFAbsoluteTimeGetCurrent()
            var value: AnyObject?
            let result = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &value)
            if result != .success, CFAbsoluteTimeGetCurrent() - started > 0.09 {
                timeouts += 1
                if timeouts >= 2 { break }
                continue
            }
            guard result == .success, let subrole = value as? String,
                  subrole == kAXStandardWindowSubrole || subrole == kAXDialogSubrole else { continue }
            var id = CGWindowID(0)
            if _AXUIElementGetWindow(element, &id) == .success, id != 0 { found[id] = element }
        }
        return found
    }

    // MARK: - Accessibility

    private static func axWindows(pid: pid_t) -> AXApp {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, axTimeout)
        var value: AnyObject?
        let result = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
        guard result == .success, let elements = value as? [AXUIElement] else {
            return AXApp(answered: result == .success, windows: [])
        }
        let windows: [AXWindow] = elements.compactMap { element in
            AXUIElementSetMessagingTimeout(element, axTimeout)
            var id = CGWindowID(0)
            guard _AXUIElementGetWindow(element, &id) == .success, id != 0 else { return nil }
            return AXWindow(
                id: id, element: element,
                title: string(element, kAXTitleAttribute),
                subrole: string(element, kAXSubroleAttribute),
                minimized: bool(element, kAXMinimizedAttribute)
            )
        }
        return AXApp(answered: true, windows: windows)
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func bool(_ element: AXUIElement, _ attribute: String) -> Bool {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return false }
        return (value as? Bool) ?? false
    }

    /// A document window or a dialog. Palettes, sheets and other helper windows are left out; a window whose app
    /// doesn't say what it is counts when it is big enough to be one.
    private static func isSwitchable(subrole: String?, size: CGSize) -> Bool {
        guard let subrole, subrole != kAXUnknownSubrole else { return size.width >= 200 && size.height >= 120 }
        return subrole == kAXStandardWindowSubrole || subrole == kAXDialogSubrole
    }

    private static func displayTitle(_ ax: String?, _ cg: String?, _ app: NSRunningApplication) -> String {
        if let ax, !ax.isEmpty { return ax }
        if let cg, !cg.isEmpty { return cg }
        return app.localizedName ?? "Window"
    }

    // MARK: - Window server

    private static func cgWindows(_ options: CGWindowListOption) -> [CGWin] {
        guard let raw = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        return raw.compactMap { info in
            guard let number = info[kCGWindowNumber as String] as? Int,
                  let pid = info[kCGWindowOwnerPID as String] as? Int else { return nil }
            var size = CGSize.zero
            if let bounds = info[kCGWindowBounds as String] as? NSDictionary,
               let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) {
                size = rect.size
            }
            return CGWin(
                id: CGWindowID(number),
                pid: pid_t(pid),
                layer: info[kCGWindowLayer as String] as? Int ?? 0,
                size: size,
                alpha: info[kCGWindowAlpha as String] as? Double ?? 1,
                name: info[kCGWindowName as String] as? String
            )
        }
    }

    /// The Space showing on each display.
    private static func currentSpaceIDs() -> Set<UInt64> {
        var ids = Set<UInt64>()
        guard let displays = CGSCopyManagedDisplaySpaces(CGSMainConnectionID()) as? [[String: Any]] else { return ids }
        for display in displays {
            guard let current = display["Current Space"] as? [String: Any] else { continue }
            if let id = (current["id64"] ?? current["ManagedSpaceID"]) as? NSNumber { ids.insert(id.uint64Value) }
        }
        return ids
    }

    private static func spaceIDs(of window: CGWindowID) -> Set<UInt64> {
        let ids = [NSNumber(value: window)] as CFArray
        guard let spaces = CGSCopySpacesForWindows(CGSMainConnectionID(), 7, ids) as? [NSNumber] else { return [] }
        return Set(spaces.map(\.uint64Value))
    }
}

// MARK: - Focus

enum WindowFocus {
    /// Brings one window to the front, wherever it is: unhides its app, takes it out of the Dock, switches to its
    /// Space. Call off the main thread: Accessibility calls wait on the target app.
    static func focus(_ window: SwitcherWindow) {
        if window.app.isHidden { window.app.unhide() }

        var element = window.axElement
        if let element, isMinimized(element) { unminimize(element) }

        var psn = ProcessSerialNumber()
        _ = GetProcessForPID(window.pid, &psn)
        _ = _SLPSSetFrontProcessWithOptions(&psn, window.id, SLPSMode.userGenerated.rawValue)
        WindowUtil.makeKeyWindow(&psn, windowID: window.id)

        if element == nil {
            element = SwitcherWindowList.windowsByToken(pid: window.pid)[window.id]
            if let element, isMinimized(element) { unminimize(element) }
        }
        if let element {
            AXUIElementPerformAction(element, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        }
    }

    private static func isMinimized(_ element: AXUIElement) -> Bool {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &value) == .success else { return false }
        return (value as? Bool) ?? false
    }

    private static func unminimize(_ element: AXUIElement) {
        AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
    }
}
