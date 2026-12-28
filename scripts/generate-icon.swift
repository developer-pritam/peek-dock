#!/usr/bin/env swift
// Draws the PeekDock icon and writes every size the app and the website need.
//
//   swift scripts/generate-icon.swift                 # WindowManager/Assets.xcassets/AppIcon.appiconset + docs/assets
//   swift scripts/generate-icon.swift --sheet out.png # every design side by side, at Dock and menu sizes
//
// The icon is flat on purpose: one dark tile, a white window above a Dock, and the hovered app in blue. It has to
// read at 16 px, where gradients, glass and glows turn to mud.
import AppKit

// MARK: - Helpers

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func withState(_ body: () -> Void) {
    NSGraphicsContext.current!.saveGraphicsState()
    body()
    NSGraphicsContext.current!.restoreGraphicsState()
}

func rounded(_ r: NSRect, _ radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
}

/// The standard macOS icon tile: inset from the canvas, with a soft drop shadow. Contents are clipped to it.
func tileRect(_ canvas: NSRect) -> NSRect { canvas.insetBy(dx: canvas.width * 0.098, dy: canvas.width * 0.098) }

func tile(_ canvas: NSRect, top: UInt32, bottom: UInt32, contents: (NSRect) -> Void) {
    let t = tileRect(canvas)
    let path = rounded(t, t.width * 0.225)
    withState {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(white: 0, alpha: 0.3)
        shadow.shadowBlurRadius = canvas.width * 0.03
        shadow.shadowOffset = NSSize(width: 0, height: -canvas.width * 0.012)
        shadow.set()
        NSColor.black.setFill()
        path.fill()
    }
    withState {
        path.addClip()
        NSGradient(colors: [rgb(top), rgb(bottom)])!.draw(in: t, angle: -90)
        contents(t)
    }
}

// MARK: - The mark

struct Palette {
    let window: NSColor
    let titleBar: NSColor
    let dock: NSColor
    let app: NSColor
    let hovered: NSColor
}

/// A window with its pointer, above a Dock with three apps. The middle app is the one being hovered.
func drawPeek(in t: NSRect, _ p: Palette) {
    let w = t.width, h = t.height

    // Dock
    let dock = NSRect(x: t.midX - w * 0.35, y: t.minY + h * 0.135, width: w * 0.70, height: h * 0.16)
    p.dock.setFill()
    rounded(dock, dock.height * 0.42).fill()

    let app = w * 0.092
    for (i, offset) in [-0.2, 0, 0.2].enumerated() {
        let r = NSRect(x: t.midX + w * CGFloat(offset) - app / 2, y: dock.midY - app / 2, width: app, height: app)
        (i == 1 ? p.hovered : p.app).setFill()
        rounded(r, app * 0.3).fill()
    }

    // Window
    let window = NSRect(x: t.midX - w * 0.29, y: dock.maxY + h * 0.095, width: w * 0.58, height: h * 0.37)
    let radius = w * 0.05
    p.window.setFill()
    rounded(window, radius).fill()

    // Pointer from the window down to the hovered app
    let tip = NSBezierPath()
    let half = w * 0.042
    tip.move(to: NSPoint(x: t.midX - half, y: window.minY + 1))
    tip.line(to: NSPoint(x: t.midX + half, y: window.minY + 1))
    tip.line(to: NSPoint(x: t.midX, y: window.minY - h * 0.042))
    tip.close()
    tip.fill()

    // Title bar
    withState {
        rounded(window, radius).addClip()
        p.titleBar.setFill()
        NSRect(x: window.minX, y: window.maxY - h * 0.085, width: window.width, height: h * 0.085).fill()
    }

    // The three window buttons: what makes it a Mac window and not a speech bubble.
    let button = h * 0.034
    for (i, colour) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
        rgb(UInt32(colour)).setFill()
        NSBezierPath(ovalIn: NSRect(x: window.minX + w * 0.04 + CGFloat(i) * button * 1.55,
                                    y: window.maxY - h * 0.0425 - button / 2, width: button, height: button)).fill()
    }
}

struct Design {
    let name: String
    let draw: (NSRect) -> Void
}

let designs: [Design] = [
    Design(name: "Graphite") { canvas in
        tile(canvas, top: 0x2A2D36, bottom: 0x15161A) { t in
            drawPeek(in: t, Palette(window: .white, titleBar: rgb(0xD5D9E0), dock: rgb(0xFFFFFF, 0.16),
                                    app: rgb(0xFFFFFF, 0.5), hovered: rgb(0x4C9DFF)))
        }
    },
    Design(name: "Blue") { canvas in
        tile(canvas, top: 0x3B8BFF, bottom: 0x1F66E0) { t in
            drawPeek(in: t, Palette(window: .white, titleBar: rgb(0xD6E4FF), dock: rgb(0x0B2E6E, 0.35),
                                    app: rgb(0xFFFFFF, 0.55), hovered: .white))
        }
    },
    Design(name: "Light") { canvas in
        tile(canvas, top: 0xF4F5F7, bottom: 0xDDE0E6) { t in
            drawPeek(in: t, Palette(window: rgb(0x1F2229), titleBar: rgb(0x3A3F4A), dock: rgb(0x000000, 0.12),
                                    app: rgb(0x000000, 0.35), hovered: rgb(0x2F7BF6)))
        }
    },
]

/// The design the app ships with.
let chosen = "Graphite"

// MARK: - Output

func bitmap(_ width: Int, _ height: Int, _ draw: () -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func png(_ design: Design, _ px: Int) -> Data {
    bitmap(px, px) { design.draw(NSRect(x: 0, y: 0, width: px, height: px)) }.representation(using: .png, properties: [:])!
}

let arguments = CommandLine.arguments
if let i = arguments.firstIndex(of: "--sheet"), i + 1 < arguments.count {
    // Each design at 256, 64, 32 and 16 px, on a light half and a dark half.
    let column = 300, row = 420
    let sheet = bitmap(column * designs.count, row * 2) {
        for (half, background) in [rgb(0xECEDEF), rgb(0x1B1C1F)].enumerated() {
            background.setFill()
            NSRect(x: 0, y: half * row, width: column * designs.count, height: row).fill()
            for (n, design) in designs.enumerated() {
                let x = CGFloat(n * column), y = CGFloat(half * row)
                design.draw(NSRect(x: x + 22, y: y + 140, width: 256, height: 256))
                var cursor = x + 40
                for size in [64, 32, 16] as [CGFloat] {
                    design.draw(NSRect(x: cursor, y: y + 50, width: size, height: size))
                    cursor += size + 24
                }
                let label = NSAttributedString(string: design.name, attributes: [
                    .font: NSFont.systemFont(ofSize: 14, weight: .semibold),
                    .foregroundColor: half == 0 ? NSColor.black : NSColor.white,
                ])
                label.draw(at: NSPoint(x: x + 40, y: y + 16))
            }
        }
    }
    try! sheet.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: arguments[i + 1]))
    print("✓ \(arguments[i + 1])")
    exit(0)
}

let design = designs.first { $0.name == chosen }!
let iconset = URL(fileURLWithPath: "WindowManager/Assets.xcassets/AppIcon.appiconset")
for (px, name) in [(16, "16x16"), (32, "16x16@2x"), (32, "32x32"), (64, "32x32@2x"), (128, "128x128"),
                   (256, "128x128@2x"), (256, "256x256"), (512, "256x256@2x"), (512, "512x512"), (1024, "512x512@2x")] {
    try! png(design, px).write(to: iconset.appendingPathComponent("icon_\(name).png"))
}
print("✓ \(iconset.path) (\(chosen))")

let assets = URL(fileURLWithPath: "docs/assets")
for (px, name) in [(512, "icon.png"), (64, "favicon.png"), (180, "apple-touch-icon.png")] {
    try! png(design, px).write(to: assets.appendingPathComponent(name))
}
print("✓ docs/assets/{icon,favicon,apple-touch-icon}.png")
