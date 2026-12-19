import AppKit

func color(_ rgb: Int, _ alpha: CGFloat = 1) -> CGColor {
  CGColor(
    srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
    blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

func mark(_ ctx: CGContext) {
  ctx.translateBy(x: 96, y: 928)
  ctx.scaleBy(x: 13, y: -13)
  let bounds = CGRect(x: 0, y: 0, width: 64, height: 64)
  let tile = CGPath(roundedRect: bounds, cornerWidth: 15.4, cornerHeight: 15.4, transform: nil)
  ctx.addPath(tile)
  ctx.clip()
  let palette = [color(0xff783b), color(0xff5421), color(0xf33510)]
  let gradient = CGGradient(
    colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: palette as CFArray,
    locations: [0, 0.54, 1])!
  ctx.drawLinearGradient(
    gradient, start: CGPoint(x: 21, y: 0), end: CGPoint(x: 43, y: 64),
    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
  ctx.addPath(tile)
  ctx.setStrokeColor(color(0xffffff, 0.22))
  ctx.setLineWidth(0.7)
  ctx.strokePath()
  let center = CGPoint(x: 29.1, y: 34.9)
  Mark.draw(in: ctx, center: center, scale: 1, ink: color(0x1d1410), dot: color(0xfff7df))
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let n = size * scale
    let bitmap = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: Double(n) / 1024, y: Double(n) / 1024)
    mark(context.cgContext)
    context.flushGraphics()
    let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
    try bitmap.representation(using: .png, properties: [:])!.write(
      to: folder.appendingPathComponent(name))
  }
}
