import SwiftUI

struct ThumbnailView: View {
    let window: WindowInfo
    let onTap: () -> Void

    @State private var isHovered = false
    @AppStorage("showMinimizedBadge") private var showMinimizedBadge = true
    @AppStorage("thumbnailScale")     private var thumbnailScale: Double = 1.0

    private let baseWidth:  CGFloat = 160
    private let baseHeight: CGFloat = 105
    private var thumbnailWidth:  CGFloat { baseWidth  * CGFloat(thumbnailScale) }
    private var thumbnailHeight: CGFloat { baseHeight * CGFloat(thumbnailScale) }

    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .topLeading) {
                // ── Background ──
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(isHovered ? 0.1 : 0.05))
                    .frame(width: thumbnailWidth, height: thumbnailHeight)

                // ── Screenshot or placeholder ──
                if let cgImage = window.image {
                    Image(decorative: cgImage, scale: 1.0)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: thumbnailWidth, maxHeight: thumbnailHeight)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.secondary.opacity(0.2))
                            .frame(width: thumbnailWidth, height: thumbnailHeight)
                        Image(systemName: "macwindow")
                            .font(.system(size: 32))
                            .foregroundColor(.secondary)
                    }
                }

                // ── Minimized badge ──
                if window.isMinimized && showMinimizedBadge {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Text("Minimized")
                                .font(.system(size: 10, weight: .medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color(nsColor: .windowBackgroundColor).opacity(0.92),
                                            in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                .padding(6)
                        }
                    }
                    .frame(width: thumbnailWidth, height: thumbnailHeight)
                }

                // ── Action buttons (top-left, shown on hover) ──
                if isHovered {
                    HStack(spacing: 5) {
                        WindowActionButton(icon: "xmark", color: Color(red: 1, green: 0.37, blue: 0.34)) {
                            window.close()
                        }
                        WindowActionButton(icon: "minus", color: Color(red: 1, green: 0.74, blue: 0.18)) {
                            window.minimize()
                        }
                        WindowActionButton(icon: "arrow.up.left.and.arrow.down.right", color: Color(red: 0.16, green: 0.78, blue: 0.25)) {
                            window.toggleFullscreen()
                        }
                    }
                    .padding(6)
                }
            }
            .frame(width: thumbnailWidth, height: thumbnailHeight)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isHovered ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: isHovered ? 2.5 : 0.5)
            )

            // ── Window title ──
            Text(window.windowName ?? "Untitled")
                .font(.system(size: 11, weight: isHovered ? .semibold : .regular))
                .foregroundColor(isHovered ? .primary : .secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: thumbnailWidth)
        }
        .onHover { isHovered = $0 }
        .onTapGesture { onTap() }
        .help(window.windowName ?? "Untitled")
    }
}

// MARK: - Action Button

private struct WindowActionButton: View {
    let icon: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(color)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.15), lineWidth: 0.5))
                    .frame(width: 16, height: 16)
                Image(systemName: icon)
                    .font(.system(size: 7, weight: .black))
                    .foregroundColor(Color.black.opacity(0.6))
            }
        }
        .buttonStyle(.plain)
    }
}
