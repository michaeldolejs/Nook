// Renders the app icon to a 1024 × 1024 PNG. Usage: swift tools/make-icon.swift <output.png>
import AppKit

let size: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

// Background: rounded square on the macOS icon grid (824 px centred on the canvas).
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: NSColor.black.withAlphaComponent(0.3).cgColor)
ctx.addPath(tilePath)
ctx.setFillColor(NSColor.black.cgColor)
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(tilePath)
ctx.clip()
let colors = [NSColor(calibratedRed: 0.99, green: 0.62, blue: 0.24, alpha: 1).cgColor,
              NSColor(calibratedRed: 0.93, green: 0.36, blue: 0.20, alpha: 1).cgColor] as CFArray
let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.minY), options: [])

// Notch hanging from the top edge, with flared corners at the top.
let w: CGFloat = 470, h: CGFloat = 250, ear: CGFloat = 34, r: CGFloat = 78
let x0 = tile.midX - w / 2 - ear, x1 = tile.midX + w / 2 + ear, top = tile.maxY, bottom = tile.maxY - h
let notch = CGMutablePath()
notch.move(to: CGPoint(x: x0, y: top))
notch.addQuadCurve(to: CGPoint(x: x0 + ear, y: top - ear), control: CGPoint(x: x0 + ear, y: top))
notch.addLine(to: CGPoint(x: x0 + ear, y: bottom + r))
notch.addQuadCurve(to: CGPoint(x: x0 + ear + r, y: bottom), control: CGPoint(x: x0 + ear, y: bottom))
notch.addLine(to: CGPoint(x: x1 - ear - r, y: bottom))
notch.addQuadCurve(to: CGPoint(x: x1 - ear, y: bottom + r), control: CGPoint(x: x1 - ear, y: bottom))
notch.addLine(to: CGPoint(x: x1 - ear, y: top - ear))
notch.addQuadCurve(to: CGPoint(x: x1, y: top), control: CGPoint(x: x1 - ear, y: top))
notch.closeSubpath()
ctx.addPath(notch)
ctx.setFillColor(NSColor.black.cgColor)
ctx.fillPath()

// Four equaliser bars inside the notch.
let heights: [CGFloat] = [60, 120, 84, 44]
let barWidth: CGFloat = 30, gap: CGFloat = 26
let total = CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * gap
let centerY = bottom + h / 2 - 8
for (i, barHeight) in heights.enumerated() {
    let bar = CGRect(x: tile.midX - total / 2 + CGFloat(i) * (barWidth + gap), y: centerY - barHeight / 2,
                     width: barWidth, height: barHeight)
    ctx.addPath(CGPath(roundedRect: bar, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil))
}
ctx.setFillColor(NSColor.white.cgColor)
ctx.fillPath()
ctx.restoreGState()

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
