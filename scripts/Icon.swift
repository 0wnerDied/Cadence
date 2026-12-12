import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let sizes = [16, 32, 128, 256, 512]

func drawIcon() throws {
  let tile = NSBezierPath(
    roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 188, yRadius: 188)
  let light = NSColor(srgbRed: 1, green: 0.52, blue: 0.28, alpha: 1)
  let dark = NSColor(srgbRed: 0.76, green: 0.06, blue: 0.38, alpha: 1)
  NSGradient(colors: [light, .systemPink, dark])?.draw(in: tile, angle: -60)
  NSColor.white.setStroke()
  let arc = NSBezierPath()
  arc.appendArc(withCenter: NSPoint(x: 512, y: 512), radius: 248, startAngle: 44, endAngle: 316)
  arc.lineCapStyle = .round
  arc.lineWidth = 88
  arc.stroke()
  let play = NSBezierPath()
  play.move(to: NSPoint(x: 485, y: 625))
  play.line(to: NSPoint(x: 669, y: 512))
  play.line(to: NSPoint(x: 485, y: 399))
  play.close()
  play.lineWidth = 48
  play.lineJoinStyle = .round
  NSColor.white.setFill()
  play.fill()
  play.stroke()
}

for side in sizes {
  for scale in 1...2 {
    let pixels = side * scale
    guard
      let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0), let context = NSGraphicsContext(bitmapImageRep: bitmap)
    else { throw CocoaError(.fileWriteUnknown) }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let factor = CGFloat(pixels) / 1024
    context.cgContext.scaleBy(x: factor, y: factor)
    try drawIcon()
    NSGraphicsContext.restoreGraphicsState()
    let suffix = scale == 2 ? "@2x" : ""
    let file = output.appendingPathComponent("icon_\(side)x\(side)\(suffix).png")
    guard let data = bitmap.representation(using: .png, properties: [:]) else {
      throw CocoaError(.fileWriteUnknown)
    }
    try data.write(to: file)
  }
}
