import AppKit
import CoreGraphics

let size = CGSize(width: 1024, height: 1024)
let image = NSImage(size: size)

image.lockFocus()
guard let ctx = NSGraphicsContext.current?.cgContext else {
    fatalError("No CGContext")
}

// 1. macOS squircle background (indigo -> vibrant royal blue -> cyan gradient)
let rect = CGRect(x: 84, y: 84, width: 856, height: 856)
let cornerRadius: CGFloat = 192
let bgPath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

ctx.saveGState()
ctx.addPath(bgPath)
ctx.clip()

let colorSpace = CGColorSpaceCreateDeviceRGB()
let bgColors = [
    CGColor(red: 0.14, green: 0.22, blue: 0.85, alpha: 1.0),
    CGColor(red: 0.22, green: 0.49, blue: 0.98, alpha: 1.0),
    CGColor(red: 0.08, green: 0.72, blue: 0.95, alpha: 1.0)
] as CFArray
let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0])!
ctx.drawLinearGradient(
    bgGradient,
    start: CGPoint(x: 84, y: 84),
    end: CGPoint(x: 940, y: 940),
    options: []
)
ctx.restoreGState()

// Subtle inner border
ctx.saveGState()
ctx.addPath(bgPath)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.25))
ctx.setLineWidth(6)
ctx.strokePath()
ctx.restoreGState()

// 2. White Calendar Card in the center
let cardRect = CGRect(x: 212, y: 210, width: 600, height: 570)
let cardRadius: CGFloat = 96
let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cardRadius, cornerHeight: cardRadius, transform: nil)

// Card drop shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -20), blur: 40, color: CGColor(red: 0, green: 0.05, blue: 0.25, alpha: 0.38))
ctx.addPath(cardPath)
ctx.setFillColor(CGColor(red: 0.99, green: 0.99, blue: 1.0, alpha: 1.0))
ctx.fillPath()
ctx.restoreGState()

// 3. Red/Coral Top Calendar Header Banner
ctx.saveGState()
ctx.addPath(cardPath)
ctx.clip()

let headerRect = CGRect(x: 212, y: 615, width: 600, height: 165)
let headerColors = [
    CGColor(red: 1.0, green: 0.28, blue: 0.36, alpha: 1.0),
    CGColor(red: 1.0, green: 0.45, blue: 0.26, alpha: 1.0)
] as CFArray
let headerGradient = CGGradient(colorsSpace: colorSpace, colors: headerColors, locations: [0.0, 1.0])!
ctx.saveGState()
ctx.clip(to: headerRect)
ctx.drawLinearGradient(
    headerGradient,
    start: CGPoint(x: 212, y: 615),
    end: CGPoint(x: 812, y: 780),
    options: []
)
ctx.restoreGState()

// Calendar binding rings
for ringX in [345.0, 679.0] {
    let ringRect = CGRect(x: ringX - 18, y: 725, width: 36, height: 78)
    let ringPath = CGPath(roundedRect: ringRect, cornerWidth: 18, cornerHeight: 18, transform: nil)
    ctx.addPath(ringPath)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.95))
    ctx.fillPath()
}

// 4. Meeting Video Camera & Clock Symbol inside the calendar body
if let symbol = NSImage(systemSymbolName: "video.fill", accessibilityDescription: nil) {
    let symConfig = NSImage.SymbolConfiguration(pointSize: 210, weight: .bold)
    if let configured = symbol.withSymbolConfiguration(symConfig) {
        let tinted = NSImage(size: configured.size)
        tinted.lockFocus()
        NSColor(calibratedRed: 0.16, green: 0.38, blue: 0.92, alpha: 1.0).set()
        let symRect = NSRect(origin: .zero, size: configured.size)
        configured.draw(in: symRect)
        symRect.fill(using: .sourceAtop)
        tinted.unlockFocus()

        let drawW = configured.size.width
        let drawH = configured.size.height
        tinted.draw(
            in: NSRect(
                x: 512 - drawW / 2,
                y: 410 - drawH / 2,
                width: drawW,
                height: drawH
            )
        )
    }
}

ctx.restoreGState()

// 5. Green "Live / Up Next" Clock Badge in bottom-right corner of card
let badgeCenter = CGPoint(x: 740, y: 265)
let badgeRadius: CGFloat = 115
let badgeRect = CGRect(
    x: badgeCenter.x - badgeRadius,
    y: badgeCenter.y - badgeRadius,
    width: badgeRadius * 2,
    height: badgeRadius * 2
)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 22, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.3))
ctx.fillEllipse(in: badgeRect)
let badgeColors = [
    CGColor(red: 0.08, green: 0.78, blue: 0.42, alpha: 1.0),
    CGColor(red: 0.18, green: 0.88, blue: 0.52, alpha: 1.0)
] as CFArray
let badgeGrad = CGGradient(colorsSpace: colorSpace, colors: badgeColors, locations: [0.0, 1.0])!
ctx.saveGState()
ctx.addEllipse(in: badgeRect)
ctx.clip()
ctx.drawLinearGradient(
    badgeGrad,
    start: CGPoint(x: badgeRect.minX, y: badgeRect.minY),
    end: CGPoint(x: badgeRect.maxX, y: badgeRect.maxY),
    options: []
)
ctx.restoreGState()

ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1.0))
ctx.setLineWidth(14)
ctx.strokeEllipse(in: badgeRect)

// Clock hands inside green badge
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1.0))
ctx.setLineCap(.round)
ctx.setLineWidth(16)
ctx.move(to: badgeCenter)
ctx.addLine(to: CGPoint(x: badgeCenter.x, y: badgeCenter.y + 58))
ctx.move(to: badgeCenter)
ctx.addLine(to: CGPoint(x: badgeCenter.x + 44, y: badgeCenter.y - 18))
ctx.strokePath()
ctx.restoreGState()

image.unlockFocus()

guard let tiffData = image.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: tiffData),
      let pngData = bitmap.representation(using: .png, properties: [:]) else {
    fatalError("Could not encode PNG")
}

let currentDir = FileManager.default.currentDirectoryPath
let outputURL = URL(fileURLWithPath: "\(currentDir)/AppIcon1024.png")
try pngData.write(to: outputURL)
print("Saved 1024x1024 icon to \(outputURL.path)")
