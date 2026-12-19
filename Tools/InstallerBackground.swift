import AppKit

// Match the Finder window and icon centers in dmg-settings.py.
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for scale in 1...2 {
  let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: 560 * scale, pixelsHigh: 320 * scale,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  let context = NSGraphicsContext(bitmapImageRep: bitmap)!
  NSGraphicsContext.current = context
  let ctx = context.cgContext
  ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
  let bounds = NSRect(x: 0, y: 0, width: 560, height: 320)
  NSGradient(starting: .white, ending: NSColor(srgbRed: 1, green: 0.95, blue: 0.91, alpha: 1))!
    .draw(in: bounds, angle: -90)
  let line = NSMutableParagraphStyle()
  line.alignment = .center
  func label(_ text: String, y: CGFloat, font: NSFont, color: NSColor) {
    (text as NSString).draw(
      in: NSRect(x: 0, y: y, width: 560, height: 34),
      withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: line])
  }
  label(
    "Install Volume Control", y: 251, font: .systemFont(ofSize: 24, weight: .semibold),
    color: .init(white: 0.12, alpha: 1))
  label(
    "Drag Volume Control to Applications, then open it from there.", y: 17,
    font: .systemFont(ofSize: 14), color: .init(white: 0.28, alpha: 1))
  ctx.setStrokeColor(NSColor(srgbRed: 0.96, green: 0.3, blue: 0.09, alpha: 1).cgColor)
  ctx.setLineWidth(5)
  ctx.setLineCap(.round)
  ctx.setLineJoin(.round)
  ctx.addLines(between: [CGPoint(x: 248, y: 162), CGPoint(x: 310, y: 162)])
  ctx.addLines(between: [
    CGPoint(x: 294, y: 178), CGPoint(x: 310, y: 162), CGPoint(x: 294, y: 146),
  ])
  ctx.strokePath()
  context.flushGraphics()
  let file = scale == 1 ? "install.png" : "install@2x.png"
  try bitmap.representation(using: .png, properties: [:])!.write(
    to: folder.appendingPathComponent(file))
}
