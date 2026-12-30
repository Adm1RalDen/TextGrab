// Малює іконку програми 1024×1024 у PNG:  swift icon.swift AppIcon.png
// Потім ./make-icon.sh перетворює її на AppIcon.icns.

import AppKit

let S: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
let gc = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = gc
let ctx = gc.cgContext

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [r / 255, g / 255, b / 255, a])!
}

/// Плитка в стилі macOS: заокруглений квадрат із тінню, градієнтом і м'яким відблиском згори.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil)

func drawTile(top: CGColor, bottom: CGColor) {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: rgb(0, 0, 0, 0.35))
    ctx.addPath(tilePath)
    ctx.setFillColor(bottom)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [top, bottom] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 512, y: tile.maxY), end: CGPoint(x: 512, y: tile.minY), options: [])
    let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: [rgb(255, 255, 255, 0.22), rgb(255, 255, 255, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 330, y: 900), startRadius: 0,
                           endCenter: CGPoint(x: 330, y: 900), endRadius: 640, options: [])
    ctx.restoreGState()

    ctx.addPath(CGPath(roundedRect: tile.insetBy(dx: 3, dy: 3), cornerWidth: 183, cornerHeight: 183, transform: nil))
    ctx.setStrokeColor(rgb(255, 255, 255, 0.14))
    ctx.setLineWidth(6)
    ctx.strokePath()
}

func save() {
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
}

// TextGrab: рамка виділення з літерами всередині на синій плитці.
drawTile(top: rgb(92, 150, 255), bottom: rgb(64, 60, 214))

// Чотири кутики рамки захоплення.
let f = CGRect(x: 250, y: 250, width: 524, height: 524)
let arm: CGFloat = 132, r: CGFloat = 46
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 18, color: rgb(10, 20, 90, 0.45))
ctx.setStrokeColor(rgb(255, 255, 255))
ctx.setLineWidth(46)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)
for (cx, cy, dx, dy) in [(f.minX, f.maxY, 1.0, -1.0), (f.maxX, f.maxY, -1.0, -1.0),
                         (f.minX, f.minY, 1.0, 1.0), (f.maxX, f.minY, -1.0, 1.0)] {
    let corner = CGPoint(x: cx, y: cy)
    ctx.move(to: CGPoint(x: corner.x + dx * arm, y: corner.y))
    ctx.addArc(tangent1End: corner, tangent2End: CGPoint(x: corner.x, y: corner.y + dy * arm), radius: r)
    ctx.addLine(to: CGPoint(x: corner.x, y: corner.y + dy * arm))
    ctx.strokePath()
}
// Літери «Aa» по центру.
let font = NSFont.systemFont(ofSize: 250, weight: .heavy)
let rounded = font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 250) } ?? font
let text = NSAttributedString(string: "Aa", attributes: [.font: rounded, .foregroundColor: NSColor.white, .kern: -6])
let size = text.size()
text.draw(at: CGPoint(x: 512 - size.width / 2, y: 512 - size.height / 2 + 6))
ctx.restoreGState()
// Блимаючий курсор праворуч від літер.
ctx.setFillColor(rgb(255, 220, 110))
ctx.addPath(CGPath(roundedRect: CGRect(x: 512 + size.width / 2 + 6, y: 430, width: 20, height: 176),
                   cornerWidth: 10, cornerHeight: 10, transform: nil))
ctx.fillPath()
save()
