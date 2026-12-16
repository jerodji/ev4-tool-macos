import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
func render(_ points: Int, _ scale: Int) throws {
    let size = points * scale
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let c = NSGraphicsContext(bitmapImageRep: image)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = c
    let factor = CGFloat(size) / 1024
    c.cgContext.scaleBy(x: factor, y: factor)
    let base = NSBezierPath(roundedRect: NSRect(x: 85, y: 85, width: 854, height: 854), xRadius: 192, yRadius: 192)
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.19)
    shadow.shadowOffset = NSSize(width: 0, height: -12 * factor)
    shadow.shadowBlurRadius = 26 * factor
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    NSColor(calibratedRed: 0.06, green: 0.48, blue: 0.65, alpha: 1).setFill()
    base.fill()
    NSGraphicsContext.restoreGraphicsState()
    let colors = [NSColor(calibratedRed: 0.05, green: 0.79, blue: 0.73, alpha: 1),
                  NSColor(calibratedRed: 0.02, green: 0.52, blue: 0.70, alpha: 1),
                  NSColor(calibratedRed: 0.08, green: 0.25, blue: 0.62, alpha: 1)]
    NSGradient(colors: colors)!.draw(in: base, angle: -64)
    NSColor.white.withAlphaComponent(0.28).setStroke()
    base.lineWidth = 5
    base.stroke()
    let panel = NSBezierPath(roundedRect: NSRect(x: 203, y: 273, width: 618, height: 478), xRadius: 83, yRadius: 83)
    panel.windingRule = .evenOdd
    if size >= 32 {
        for i in 0..<5 {
            for y in [307, 679] {
                panel.appendRoundedRect(NSRect(x: 254 + 112 * i, y: y, width: 68, height: 38),
                                        xRadius: 13, yRadius: 13)
            }
        }
    }
    let play = NSBezierPath()
    play.move(to: NSPoint(x: 434, y: 411))
    play.curve(to: NSPoint(x: 473, y: 388), controlPoint1: NSPoint(x: 434, y: 388),
               controlPoint2: NSPoint(x: 452, y: 377))
    play.line(to: NSPoint(x: 654, y: 490))
    play.curve(to: NSPoint(x: 654, y: 534), controlPoint1: NSPoint(x: 674, y: 501),
               controlPoint2: NSPoint(x: 674, y: 523))
    play.line(to: NSPoint(x: 473, y: 636))
    play.curve(to: NSPoint(x: 434, y: 613), controlPoint1: NSPoint(x: 452, y: 647),
               controlPoint2: NSPoint(x: 434, y: 636))
    play.close()
    panel.append(play)
    NSColor.white.withAlphaComponent(0.97).setFill()
    panel.fill()
    c.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
    try image.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
}
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] { try render(size, scale) }
}
