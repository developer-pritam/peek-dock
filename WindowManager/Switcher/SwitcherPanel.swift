import Cocoa
import ScreenCaptureKit
import SwiftUI

// MARK: - Layout

/// The switcher's grid for a number of windows on a screen: as few rows as fit, cells shrunk before scrolling.
struct SwitcherLayout {
    static let cellPadding: CGFloat = 8
    static let headerHeight: CGFloat = 20
    static let headerGap: CGFloat = 6
    static let spacing: CGFloat = 6
    static let padding: CGFloat = 14

    let columns: Int
    let rows: Int
    let visibleRows: Int
    let thumbnail: CGSize

    var cell: CGSize {
        CGSize(
            width: thumbnail.width + 2 * Self.cellPadding,
            height: thumbnail.height + Self.headerHeight + Self.headerGap + 2 * Self.cellPadding
        )
    }

    var panel: CGSize {
        CGSize(
            width: CGFloat(columns) * cell.width + CGFloat(columns - 1) * Self.spacing + 2 * Self.padding,
            height: CGFloat(visibleRows) * cell.height + CGFloat(visibleRows - 1) * Self.spacing + 2 * Self.padding
        )
    }

    init(count: Int, available: CGSize) {
        let count = max(count, 1)
        let room = CGSize(width: available.width * 0.92, height: available.height * 0.86)
        var chosen: (columns: Int, rows: Int, visible: Int, thumbnail: CGSize)?
        for scale in [1.0, 0.85, 0.7] as [CGFloat] {
            let thumbnail = CGSize(width: (200 * scale).rounded(), height: (124 * scale).rounded())
            let cellWidth = thumbnail.width + 2 * Self.cellPadding
            let cellHeight = thumbnail.height + Self.headerHeight + Self.headerGap + 2 * Self.cellPadding
            let maxColumns = max(1, Int((room.width - 2 * Self.padding + Self.spacing) / (cellWidth + Self.spacing)))
            let maxRows = max(1, Int((room.height - 2 * Self.padding + Self.spacing) / (cellHeight + Self.spacing)))
            let rows = Int(ceil(Double(count) / Double(maxColumns)))
            let columns = Int(ceil(Double(count) / Double(rows)))
            chosen = (columns, rows, min(rows, maxRows), thumbnail)
            if rows <= maxRows { break }
        }
        columns = chosen!.columns
        rows = chosen!.rows
        visibleRows = chosen!.visible
        thumbnail = chosen!.thumbnail
    }
}

// MARK: - Model

final class SwitcherModel: ObservableObject {
    @Published var windows: [SwitcherWindow] = []
    @Published var selectedID: CGWindowID?
    @Published var images: [CGWindowID: CGImage] = [:]
    @Published var layout = SwitcherLayout(count: 1, available: CGSize(width: 1440, height: 900))
}

// MARK: - Panel

final class SwitcherPanel: NSPanel {
    init(model: SwitcherModel, onPick: @escaping (SwitcherWindow) -> Void) {
        super.init(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView], backing: .buffered, defer: true)
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        animationBehavior = .none
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary, .ignoresCycle]

        let host = NSHostingView(rootView: SwitcherView(model: model, onPick: onPick))
        host.sizingOptions = []
        contentView = host
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func show(size: CGSize, on screen: NSScreen) {
        let area = screen.visibleFrame
        let origin = CGPoint(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded())
        setFrame(CGRect(origin: origin, size: size), display: true)
        orderFrontRegardless()
        invalidateShadow()
    }
}

// MARK: - Views

struct SwitcherView: View {
    @ObservedObject var model: SwitcherModel
    let onPick: (SwitcherWindow) -> Void

    var body: some View {
        let layout = model.layout
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.fixed(layout.cell.width), spacing: SwitcherLayout.spacing), count: layout.columns),
                    alignment: .leading,
                    spacing: SwitcherLayout.spacing
                ) {
                    ForEach(model.windows) { window in
                        SwitcherCell(
                            window: window,
                            image: model.images[window.id],
                            isSelected: window.id == model.selectedID,
                            layout: layout
                        )
                        .id(window.id)
                        .onTapGesture { onPick(window) }
                    }
                }
                .padding(SwitcherLayout.padding)
            }
            .onChange(of: model.selectedID) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
        .frame(width: layout.panel.width, height: layout.panel.height)
        .background(PanelBackground())
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
        )
    }
}

private struct SwitcherCell: View {
    let window: SwitcherWindow
    let image: CGImage?
    let isSelected: Bool
    let layout: SwitcherLayout

    private var isAway: Bool { window.place == .minimized || window.place == .hidden }

    var body: some View {
        VStack(spacing: SwitcherLayout.headerGap) {
            HStack(spacing: 6) {
                if let icon = window.app.icon {
                    Image(nsImage: icon).resizable().frame(width: 16, height: 16)
                }
                Text(window.title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if isAway {
                    Text(window.place == .minimized ? "Minimized" : "Hidden")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .fixedSize()
                }
            }
            .frame(height: SwitcherLayout.headerHeight)

            thumbnail
                .frame(width: layout.thumbnail.width, height: layout.thumbnail.height)
                .opacity(isAway ? 0.6 : 1)
        }
        .padding(SwitcherLayout.cellPadding)
        .frame(width: layout.cell.width, height: layout.cell.height)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? Color.primary.opacity(0.1) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 2.5)
        )
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let image {
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                )
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.06))
                if let icon = window.app.icon {
                    Image(nsImage: icon).resizable().frame(width: 52, height: 52)
                }
            }
        }
    }
}

/// The background of PeekDock's floating panels: a blur under a mostly solid fill, so titles stay readable over
/// a photo or a video. Plain see-through glass does not.
struct PanelBackground: View {
    var body: some View {
        ZStack {
            PanelBlur()
            Color(nsColor: .windowBackgroundColor).opacity(0.6)
        }
    }
}

/// Kept "active" because these panels never become key, and an inactive blur turns grey.
private struct PanelBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

// MARK: - Thumbnails

/// Small window pictures for the switcher, kept between uses so the grid opens with the last picture of each
/// window and replaces it as fresh ones arrive.
final class ThumbnailStore {
    static let shared = ThumbnailStore()

    private var cache: [CGWindowID: CGImage] = [:]
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "in.developerpritam.peekdock.switcher.thumbnails", qos: .userInitiated)

    func cached(for ids: [CGWindowID]) -> [CGWindowID: CGImage] {
        lock.lock(); defer { lock.unlock() }
        var result: [CGWindowID: CGImage] = [:]
        for id in ids { if let image = cache[id] { result[id] = image } }
        return result
    }

    /// Captures each window, front ones first, and hands every picture to `deliver` on the main thread.
    func refresh(_ ids: [CGWindowID], deliver: @escaping (CGWindowID, CGImage) -> Void) {
        lock.lock()
        let wanted = Set(ids)
        cache = cache.filter { wanted.contains($0.key) }
        lock.unlock()

        queue.async { [self] in
            var missing: [CGWindowID] = []
            let missingLock = NSLock()
            DispatchQueue.concurrentPerform(iterations: ids.count) { i in
                let id = ids[i]
                if let image = Self.capture(id) {
                    store(id, image, deliver)
                } else {
                    missingLock.lock(); missing.append(id); missingLock.unlock()
                }
            }
            guard !missing.isEmpty else { return }
            let stillMissing = Set(missing)
            Task.detached { [self] in
                guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) else { return }
                for window in content.windows where stillMissing.contains(window.windowID) {
                    if let image = await WindowUtil.captureWithSCK(scWindow: window) {
                        store(window.windowID, Self.downscaled(image), deliver)
                    }
                }
            }
        }
    }

    private func store(_ id: CGWindowID, _ image: CGImage, _ deliver: @escaping (CGWindowID, CGImage) -> Void) {
        lock.lock(); cache[id] = image; lock.unlock()
        DispatchQueue.main.async { deliver(id, image) }
    }

    private static func capture(_ id: CGWindowID) -> CGImage? {
        var windowID = UInt32(id)
        guard let list = CGSHWCaptureWindowList(
            CGSMainConnectionID(), &windowID, 1,
            [.ignoreGlobalClipShape, .nominalResolution, .fullSize]
        ) as? [CGImage], let image = list.first else { return nil }
        return downscaled(image)
    }

    /// At most 440 × 280 pixels: twice the largest cell, for Retina screens.
    private static func downscaled(_ image: CGImage) -> CGImage {
        let scale = min(440 / CGFloat(image.width), 280 / CGFloat(image.height), 1)
        guard scale < 1 else { return image }
        let width = max(Int(CGFloat(image.width) * scale), 1)
        let height = max(Int(CGFloat(image.height) * scale), 1)
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }
}
