import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let sizes = [16, 32, 128, 256, 512]

func color(_ rgb: Int, alpha: CGFloat = 1) -> NSColor {
  NSColor(
    srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
    blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

func tilePath() -> NSBezierPath {
  let tile = NSBezierPath()
  tile.move(to: NSPoint(x: 414, y: 924))
  tile.line(to: NSPoint(x: 610, y: 924))
  tile.curve(
    to: NSPoint(x: 924, y: 610), controlPoint1: NSPoint(x: 854, y: 924),
    controlPoint2: NSPoint(x: 924, y: 854))
  tile.line(to: NSPoint(x: 924, y: 414))
  tile.curve(
    to: NSPoint(x: 610, y: 100), controlPoint1: NSPoint(x: 924, y: 170),
    controlPoint2: NSPoint(x: 854, y: 100))
  tile.line(to: NSPoint(x: 414, y: 100))
  tile.curve(
    to: NSPoint(x: 100, y: 414), controlPoint1: NSPoint(x: 170, y: 100),
    controlPoint2: NSPoint(x: 100, y: 170))
  tile.line(to: NSPoint(x: 100, y: 610))
  tile.curve(
    to: NSPoint(x: 414, y: 924), controlPoint1: NSPoint(x: 100, y: 854),
    controlPoint2: NSPoint(x: 170, y: 924))
  tile.close()
  return tile
}

func ribbonPath(compact: Bool) -> NSBezierPath {
  let arc = NSBezierPath()
  let center = NSPoint(x: 506, y: 512)
  // Open the gap below the note at Finder and menu sizes.
  let end: CGFloat = compact ? 310 : 318
  let angle = end * .pi / 180
  let tip = NSPoint(x: center.x + 245 * cos(angle), y: center.y + 245 * sin(angle))
  arc.appendArc(withCenter: center, radius: 298, startAngle: 42, endAngle: end)
  arc.appendArc(withCenter: tip, radius: 53, startAngle: end, endAngle: end - 180)
  arc.appendArc(withCenter: center, radius: 192, startAngle: end, endAngle: 28, clockwise: true)
  arc.close()
  return arc
}

func notePath() -> NSBezierPath {
  let note = NSBezierPath()
  note.move(to: NSPoint(x: 727.5, y: 711.4))
  note.curve(
    to: NSPoint(x: 630, y: 662), controlPoint1: NSPoint(x: 694, y: 749),
    controlPoint2: NSPoint(x: 645, y: 727))
  note.line(to: NSPoint(x: 599, y: 562))
  note.curve(
    to: NSPoint(x: 443, y: 464), controlPoint1: NSPoint(x: 532, y: 581),
    controlPoint2: NSPoint(x: 443, y: 530))
  note.curve(
    to: NSPoint(x: 665, y: 496), controlPoint1: NSPoint(x: 443, y: 359),
    controlPoint2: NSPoint(x: 605, y: 383))
  note.line(to: NSPoint(x: 744, y: 640))
  note.curve(
    to: NSPoint(x: 727.5, y: 711.4), controlPoint1: NSPoint(x: 755, y: 664),
    controlPoint2: NSPoint(x: 747, y: 690))
  note.close()
  return note
}

func drawIcon(_ context: CGContext, side: Int, pixels: Int) throws {
  func fill(_ path: NSBezierPath, colors: [Int], angle: CGFloat, shadow: NSColor?) throws {
    let stops = colors.map { color($0) }
    guard let first = stops.first, let gradient = NSGradient(colors: stops) else {
      throw CocoaError(.fileWriteUnknown)
    }
    if let shadow {
      context.saveGState()
      context.setShadow(
        offset: CGSize(width: 0, height: -CGFloat(pixels) * 0.014),
        blur: CGFloat(pixels) * 0.027, color: shadow.cgColor)
      first.setFill()
      path.fill()
      context.restoreGState()
    }
    gradient.draw(in: path, angle: angle)
  }

  let tile = tilePath()
  try fill(
    tile, colors: [0xffffff, 0xfaf8ff, 0xe5e3f7], angle: -60, shadow: color(0x16112e, alpha: 0.24))
  color(0x32245d, alpha: 0.1).setStroke()
  tile.lineWidth = 2
  tile.stroke()

  let compact = side <= 32
  let shadow = compact ? nil : color(0x681b92, alpha: 0.2)
  context.translateBy(x: 28, y: 0)
  let arc = ribbonPath(compact: compact)
  try fill(arc, colors: [0xee1e4a, 0xff326d, 0xb02dcc, 0x4b49f6], angle: -87, shadow: shadow)

  // Only the returning end of the ribbon casts a shadow over the upper curve.
  context.saveGState()
  arc.addClip()
  let shade = color(0x84033b, alpha: 0.75)
  guard let fold = NSGradient(starting: shade, ending: shade.withAlphaComponent(0)) else {
    throw CocoaError(.fileWriteUnknown)
  }
  fold.draw(
    from: NSPoint(x: 642, y: 714), to: NSPoint(x: 539, y: 613),
    options: [.drawsBeforeStartingLocation])
  context.restoreGState()
  try fill(
    notePath(), colors: [0xffad53, 0xff6537, 0xff304d, 0xf0187c], angle: -109, shadow: shadow)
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
    try drawIcon(context.cgContext, side: side, pixels: pixels)
    NSGraphicsContext.restoreGraphicsState()
    let suffix = scale == 2 ? "@2x" : ""
    let file = output.appendingPathComponent("icon_\(side)x\(side)\(suffix).png")
    guard let data = bitmap.representation(using: .png, properties: [:]) else {
      throw CocoaError(.fileWriteUnknown)
    }
    try data.write(to: file)
  }
}
