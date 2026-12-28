import AppKit

/// Checks GitHub Releases for a newer PeekDock and installs it in place. No framework, no background helper.
@MainActor
final class Updater: ObservableObject {
    struct Release: Equatable {
        let version: String
        let zipURL: URL
        let pageURL: URL
    }

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(Release)
        case installing
        case failed(String)
    }

    static let shared = Updater()
    nonisolated static let repo = "developer-pritam/peek-dock"
    static let autoCheckKey = "autoCheckUpdates"

    @Published private(set) var state: State = .idle

    private let lastCheckKey = "lastUpdateCheck"
    private var timer: Timer?

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    var availableRelease: Release? {
        if case .available(let release) = state { return release }
        return nil
    }

    private var autoCheck: Bool {
        UserDefaults.standard.object(forKey: Self.autoCheckKey) as? Bool ?? true
    }

    /// Looks once now and then every few hours; a check only goes out when the last one is a day old.
    func start() {
        checkIfDue()
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkIfDue() }
        }
    }

    func checkIfDue() {
        guard autoCheck else { return }
        let last = UserDefaults.standard.object(forKey: lastCheckKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 24 * 3600 else { return }
        Task { await check() }
    }

    func check() async {
        guard state != .checking, state != .installing else { return }
        state = .checking
        do {
            var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("PeekDock/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 15
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            UserDefaults.standard.set(Date(), forKey: lastCheckKey)
            guard status == 200 else { throw UpdateError("GitHub answered with status \(status)") }
            let release = try Self.parse(data)
            state = Self.isNewer(release.version, than: currentVersion) ? .available(release) : .upToDate
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Downloads the release zip, swaps it in for the running app and starts it again. If anything goes wrong the
    /// app is left as it was and the release page opens instead.
    func install(_ release: Release) async {
        let current = Bundle.main.bundleURL
        guard current.pathExtension == "app" else {
            NSWorkspace.shared.open(release.pageURL)
            return
        }
        state = .installing
        do {
            let (zip, _) = try await URLSession.shared.download(from: release.zipURL)
            let work = FileManager.default.temporaryDirectory.appendingPathComponent("PeekDockUpdate-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            try Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])
            let newApp = work.appendingPathComponent("PeekDock.app")
            guard Bundle(url: newApp)?.bundleIdentifier == Bundle.main.bundleIdentifier else {
                throw UpdateError("The download doesn't contain PeekDock.app")
            }
            _ = try FileManager.default.replaceItemAt(current, withItemAt: newApp)
            // Start the new copy once this one has gone. -n because the app closes older copies of itself.
            let relaunch = Process()
            relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
            relaunch.arguments = ["-c", "sleep 1; /usr/bin/open -n \"$0\"", current.path]
            try relaunch.run()
            NSApp.terminate(nil)
        } catch {
            state = .failed("\(error.localizedDescription) The download page is open instead.")
            NSWorkspace.shared.open(release.pageURL)
        }
    }

    // MARK: - Helpers

    private struct UpdateError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private static func parse(_ data: Data) throws -> Release {
        struct Asset: Decodable { let name: String; let browser_download_url: URL }
        struct Payload: Decodable { let tag_name: String; let html_url: URL; let assets: [Asset] }
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        guard let asset = payload.assets.first(where: { $0.name == "PeekDock.zip" })
            ?? payload.assets.first(where: { $0.name.hasSuffix(".zip") }) else {
            throw UpdateError("The latest release has no zip attached.")
        }
        let version = payload.tag_name.hasPrefix("v") ? String(payload.tag_name.dropFirst()) : payload.tag_name
        return Release(version: version, zipURL: asset.browser_download_url, pageURL: payload.html_url)
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0 ..< max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    private static func run(_ path: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError("\(path) failed (\(process.terminationStatus)).") }
    }
}
