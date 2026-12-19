import AppKit

/// Draw in a flipped context. Used by the app icon build script.
enum Mark {
  static func draw(in ctx: CGContext, center: CGPoint, scale: CGFloat, ink: CGColor, dot: CGColor?)
  {
    ctx.saveGState()
    defer { ctx.restoreGState() }
    ctx.translateBy(x: center.x, y: center.y)
    ctx.scaleBy(x: scale, y: scale)
    ctx.rotate(by: .pi / 5.4)
    let fork = CGMutablePath()
    fork.move(to: CGPoint(x: -14, y: -23))
    fork.addCurve(
      to: CGPoint(x: -6, y: -23), control1: CGPoint(x: -14, y: -28.4),
      control2: CGPoint(x: -6, y: -28.4))
    fork.addLine(to: CGPoint(x: -6, y: -5))
    fork.addCurve(
      to: CGPoint(x: 6, y: -5), control1: CGPoint(x: -6, y: 3), control2: CGPoint(x: 6, y: 3))
    fork.addLine(to: CGPoint(x: 6, y: -23))
    fork.addCurve(
      to: CGPoint(x: 14, y: -23), control1: CGPoint(x: 6, y: -28.4),
      control2: CGPoint(x: 14, y: -28.4))
    fork.addLine(to: CGPoint(x: 14, y: -5))
    fork.addCurve(
      to: CGPoint(x: 6, y: 7.65), control1: CGPoint(x: 14, y: 0.6),
      control2: CGPoint(x: 10.7, y: 5.4))
    fork.addCurve(
      to: CGPoint(x: 4, y: 11), control1: CGPoint(x: 4.5, y: 8.4), control2: CGPoint(x: 4, y: 9))
    fork.addLine(to: CGPoint(x: 4, y: 21))
    fork.addCurve(
      to: CGPoint(x: -4, y: 21), control1: CGPoint(x: 4, y: 26.4), control2: CGPoint(x: -4, y: 26.4)
    )
    fork.addLine(to: CGPoint(x: -4, y: 11))
    fork.addCurve(
      to: CGPoint(x: -6, y: 7.65), control1: CGPoint(x: -4, y: 9),
      control2: CGPoint(x: -4.5, y: 8.4))
    fork.addCurve(
      to: CGPoint(x: -14, y: -5), control1: CGPoint(x: -10.7, y: 5.4),
      control2: CGPoint(x: -14, y: 0.6))
    fork.closeSubpath()
    ctx.setFillColor(ink)
    ctx.addPath(fork)
    ctx.fillPath()
    if let dot {
      ctx.setFillColor(dot)
      ctx.fillEllipse(in: CGRect(x: -3.6, y: -22.6, width: 7.2, height: 7.2))
    }
  }
}
