import AppKit
import AudioEngine
import SwiftUI

private func graphRect(_ size: CGSize) -> CGRect {
  CGRect(x: 9, y: 10, width: max(1, size.width - 18), height: max(1, size.height - 36))
}

// Keep the fast-moving spectrum independent of the interactive response plot.
struct SpectrumTrace: View {
  let model: Player
  @State private var levels: [Float] = []
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var body: some View {
    Canvas { context, size in
      guard levels.count > 1, levels.contains(where: { $0 > 0 }) else { return }
      let rect = graphRect(size)
      let points = levels.enumerated().map { index, level in
        CGPoint(
          x: rect.minX + rect.width * CGFloat(index) / CGFloat(levels.count - 1),
          y: rect.maxY - rect.height * CGFloat(level) * 0.91)
      }
      var trace = Path()
      trace.move(to: points[0])
      for i in 1..<points.count {
        let a = points[i - 1]
        let b = points[i]
        trace.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a)
      }
      trace.addLine(to: points[points.count - 1])
      context.stroke(trace, with: .color(.primary.opacity(0.43)), lineWidth: 1.1)
      trace.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
      trace.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
      trace.closeSubpath()
      context.fill(
        trace,
        with: .linearGradient(
          Gradient(colors: [.primary.opacity(0.28), .primary.opacity(0.07)]),
          startPoint: CGPoint(x: 0, y: rect.minY), endPoint: CGPoint(x: 0, y: rect.maxY)))
    }
    .onReceive(
      Timer.publish(every: reduceMotion ? 0.1 : 1.0 / 30, on: .main, in: .common).autoconnect()
    ) { _ in
      let next = model.spectrumLevels()
      if levels != next { levels = next }
    }
    .allowsHitTesting(false).accessibilityHidden(true)
  }
}

struct Graph: NSViewRepresentable {
  @ObservedObject var model: Player
  func makeNSView(context: Context) -> Plot { Plot(model) }
  func updateNSView(_ view: Plot, context: Context) { view.needsDisplay = true }
}

final class Plot: NSView {
  let model: Player
  private var drag: (index: Int, start: NSPoint, band: Band)?
  private var hover: Int?
  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }
  init(_ model: Player) {
    self.model = model
    super.init(frame: .zero)
    setAccessibilityLabel("Parametric equalizer")
    toolTip = "Double-click to add. Drag to tune. Scroll to adjust Q. Right-click for options."
  }
  required init?(coder: NSCoder) { nil }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
        owner: self))
  }
  private var rect: NSRect {
    graphRect(bounds.size)
  }
  private var octaves: Double { log2(model.maxHz / 20) }
  private func x(_ f: Double) -> Double { rect.minX + rect.width * log2(f / 20) / octaves }
  private func frequency(_ x: Double) -> Double {
    min(model.maxHz, max(20, 20 * pow(2, octaves * (x - rect.minX) / rect.width))).rounded()
  }
  private func level(_ y: Double) -> Double { (rect.midY - y) * 2 * model.span / rect.height }
  private func y(_ f: Double) -> Double {
    rect.midY - (model.curve?.response(f) ?? 0) * rect.height / (2 * model.span)
  }
  private func position(_ b: Band) -> NSPoint {
    NSPoint(x: x(b.hz), y: min(rect.maxY, max(rect.minY, y(b.hz))))
  }
  private func hit(_ p: NSPoint) -> Int? {
    var best: Int?
    var distance = 13.0
    for (i, b) in model.settings.bands.enumerated() {
      let pt = position(b)
      let d = hypot(pt.x - p.x, pt.y - p.y)
      if d < distance {
        best = i
        distance = d
      }
    }
    return best
  }
  private func text(_ str: String, _ x: CGFloat, _ y: CGFloat, tip: Bool = false) {
    let attr: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: tip ? 11 : 10.5, weight: tip ? .medium : .regular),
      .foregroundColor: tip ? NSColor.white : NSColor.labelColor.withAlphaComponent(0.84),
    ]
    let size = (str as NSString).size(withAttributes: attr)
    let left = max(7, min(bounds.width - size.width - 7, x - size.width / 2))
    if tip {
      NSColor(calibratedWhite: 0.1, alpha: 0.89).setFill()
      NSBezierPath(
        roundedRect: NSRect(x: left - 6, y: y - 4, width: size.width + 12, height: size.height + 8),
        xRadius: 8, yRadius: 8
      ).fill()
    }
    (str as NSString).draw(at: NSPoint(x: left, y: y), withAttributes: attr)
  }
  override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    let grid = NSBezierPath()
    for f in [20.0, 60, 200, 600, 2000, 6000, 20000] where f <= model.maxHz {
      if f > 20 && f < model.maxHz {
        grid.move(to: NSPoint(x: x(f), y: rect.minY))
        grid.line(to: NSPoint(x: x(f), y: rect.maxY))
      }
      text(f < 1000 ? String(Int(f)) : "\(Int(f/1000))k", x(f), rect.maxY + 8)
    }
    grid.lineWidth = 0.55
    NSColor.labelColor.withAlphaComponent(0.19).setStroke()
    grid.stroke()
    ctx.saveGState()
    ctx.clip(to: rect)
    ctx.setStrokeColor(NSColor.labelColor.withAlphaComponent(0.35).cgColor)
    ctx.setLineWidth(0.65)
    ctx.move(to: CGPoint(x: rect.minX, y: rect.midY))
    ctx.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
    ctx.strokePath()
    ctx.setLineDash(phase: 0, lengths: [])
    if let reference = model.reference {
      ctx.saveGState()
      ctx.setStrokeColor(NSColor.labelColor.withAlphaComponent(0.63).cgColor)
      ctx.setLineDash(phase: 0, lengths: [4, 4])
      ctx.setLineWidth(1.5)
      for i in 0...900 {
        let f = 20 * pow(2, octaves * Double(i) / 900)
        let point = CGPoint(
          x: x(f), y: rect.midY - reference.response(f) * rect.height / (2 * model.span))
        if i == 0 { ctx.move(to: point) } else { ctx.addLine(to: point) }
      }
      ctx.strokePath()
      ctx.restoreGState()
    }
    let path = CGMutablePath()
    for i in 0...900 {
      let f = 20 * pow(2, octaves * Double(i) / 900)
      let p = CGPoint(x: x(f), y: y(f))
      if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
    }
    let shade = path.mutableCopy()!
    shade.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
    shade.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
    shade.closeSubpath()
    let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    let blue =
      dark
      ? NSColor(srgbRed: 0.34, green: 0.75, blue: 1, alpha: 1)
      : NSColor(srgbRed: 0, green: 0.48, blue: 1, alpha: 1)
    let indigo =
      dark
      ? NSColor(srgbRed: 0.64, green: 0.65, blue: 1, alpha: 1)
      : NSColor(srgbRed: 0.37, green: 0.33, blue: 1, alpha: 1)
    ctx.saveGState()
    ctx.addPath(shade)
    ctx.clip()
    let fill = dark ? NSColor.white.withAlphaComponent(0.10) : blue.withAlphaComponent(0.17)
    let gradient = CGGradient(
      colorsSpace: CGColorSpaceCreateDeviceRGB(),
      colors: [fill.cgColor, fill.withAlphaComponent(0).cgColor]
        as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(
      gradient, start: CGPoint(x: 0, y: rect.minY), end: CGPoint(x: 0, y: rect.maxY), options: [])
    ctx.restoreGState()
    ctx.addPath(path)
    ctx.setLineWidth(2.55)
    ctx.setLineJoin(.round)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let ink = CGGradient(
      colorsSpace: CGColorSpaceCreateDeviceRGB(),
      colors: [blue.cgColor, blue.cgColor, indigo.cgColor] as CFArray,
      locations: [0, 0.6, 1])!
    ctx.drawLinearGradient(
      ink, start: CGPoint(x: rect.minX, y: 0), end: CGPoint(x: rect.maxX, y: 0), options: [])
    ctx.restoreGState()
    for selected in [false, true] {
      for (i, b) in model.settings.bands.enumerated() where (i == model.selected) == selected {
        let pt = position(b)
        let r: CGFloat = selected ? 6 : 4.6
        let circle = NSRect(x: pt.x - r, y: pt.y - r, width: 2 * r, height: 2 * r)
        let color = b.enabled && model.eqEnabled ? blue : NSColor.systemGray
        if selected {
          ctx.setFillColor(color.withAlphaComponent(0.24).cgColor)
          ctx.fillEllipse(in: circle.insetBy(dx: -5, dy: -5))
        }
        let center: NSColor = dark ? .black : .white
        ctx.setFillColor((selected ? color : center).cgColor)
        ctx.fillEllipse(in: circle)
        ctx.setStrokeColor((selected ? center : color).cgColor)
        ctx.setLineWidth(2.2)
        ctx.strokeEllipse(in: circle)
      }
    }
    if let i = drag?.index ?? hover, model.settings.bands.indices.contains(i) {
      let b = model.settings.bands[i]
      let pt = position(b)
      let gain = b.isPass ? "" : String(format: "  %+.1f dB", b.db)
      text(
        String(format: "%.0f Hz%@  Q %.2f", b.hz, gain, b.q), pt.x, pt.y + (pt.y < 43 ? 19 : -32),
        tip: true)
    }
  }
  private func point(_ e: NSEvent) -> NSPoint { convert(e.locationInWindow, from: nil) }
  override func menu(for event: NSEvent) -> NSMenu? {
    let p = point(event)
    if let i = hit(p) { return model.bandMenu(at: i) }
    guard rect.contains(p) else { return nil }
    return model.graphMenu(hz: frequency(p.x), level: level(p.y))
  }
  override func mouseMoved(with event: NSEvent) {
    hover = hit(point(event))
    needsDisplay = true
  }
  override func mouseExited(with event: NSEvent) {
    hover = nil
    needsDisplay = true
  }
  override func mouseDown(with event: NSEvent) {
    window?.makeFirstResponder(self)
    let p = point(event)
    if let i = hit(p) {
      model.selected = i
    } else {
      guard event.clickCount == 2, rect.contains(p), model.settings.bands.count < model.capacity
      else {
        model.selected = nil
        return
      }
      model.add(hz: frequency(p.x), level: level(p.y))
    }
    if let index = model.selected, let b = model.selectedBand {
      drag = (index, p, b)
      needsDisplay = true
    }
  }
  override func mouseDragged(with event: NSEvent) {
    guard let drag else { return }
    let p = point(event)
    let b = drag.band
    let hz = frequency(x(b.hz) + p.x - drag.start.x)
    let db = b.db + (level(p.y) - level(drag.start.y)) * (b.kind == .peak ? 1 : 2)
    model.edit(drag.index) {
      $0.hz = hz
      if !b.isPass { $0.db = max(-24, min(24, (db * 10).rounded() / 10)) }
    }
  }
  override func mouseUp(with event: NSEvent) {
    drag = nil
    hover = hit(point(event))
    needsDisplay = true
  }
  override func scrollWheel(with event: NSEvent) {
    guard let i = hit(point(event)) else { return }
    model.selected = i
    let change = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.008 : 0.065)
    model.edit(i) { $0.q = max(0.1, min(20, ($0.q * exp(change) * 100).rounded() / 100)) }
  }
  override func keyDown(with event: NSEvent) {
    guard let i = model.selected else { return super.keyDown(with: event) }
    let step = event.modifierFlags.contains(.shift) ? 10.0 : 1
    switch event.keyCode {
    case 53: model.selected = nil
    case 51, 117: model.remove()
    case 123, 124:
      model.edit(i) {
        $0.hz = min(model.maxHz, max(20, $0.hz + (event.keyCode == 123 ? -step : step)))
      }
    case 125, 126:
      model.edit(i) {
        if !$0.isPass {
          $0.db = min(24, max(-24, $0.db + (event.keyCode == 125 ? -step : step) / 10))
        }
      }
    default: super.keyDown(with: event)
    }
  }
}
extension Band {
  var isPass: Bool { kind == .lowPass || kind == .highPass }
}
