import AppKit
import AudioEngine
import Carbon.HIToolbox
import SwiftUI

/// The interactive frequency response plot.
struct ResponseGraph: NSViewRepresentable {
  @ObservedObject var model: AppModel

  func makeNSView(context: Context) -> ResponseGraphView { ResponseGraphView(model: model) }
  func updateNSView(_ view: ResponseGraphView, context: Context) { view.needsDisplay = true }
}

final class ResponseGraphView: NSView {
  private enum Style {
    static let gridFrequencies: [Double] = [20, 60, 200, 600, 2000, 6000, 20000]
    static let labelOffset: CGFloat = 8
    static let curveSamples = 900
    static let curveWidth: CGFloat = 2.55
    static let referenceWidth: CGFloat = 1.5
    static let referenceDash: [CGFloat] = [4, 4]
    static let handleRadius: CGFloat = 4.6
    static let selectedHandleRadius: CGFloat = 6
    static let selectionHalo: CGFloat = 5
    static let handleStroke: CGFloat = 2.2
    static let tooltipMargin: CGFloat = 7
    /// Tooltips flip below a handle closer than this to the top.
    static let tooltipFlipHeight: CGFloat = 43
  }

  private enum Interaction {
    /// Handles respond within this distance in points.
    static let hitRadius: CGFloat = 13
    static let preciseScrollQRate = 0.008
    static let wheelScrollQRate = 0.065
    static let fineFrequencyStepOctaves = 1.0 / 24
    static let coarseFrequencyStepOctaves = 1.0 / 3
    static let fineGainStepDB = 0.1
    static let coarseGainStepDB = 1.0
  }

  private struct Drag {
    let index: Int
    let start: NSPoint
    let band: Band
  }

  let model: AppModel
  private var eq: EQDocument { model.eq }
  private var drag: Drag?
  private var hoveredIndex: Int?

  init(model: AppModel) {
    self.model = model
    super.init(frame: .zero)
    setAccessibilityLabel("Parametric equalizer")
    toolTip = "Double-click to add. Drag to tune. Scroll to adjust Q. Right-click for options."
  }

  required init?(coder: NSCoder) { nil }

  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
        owner: self))
  }

  private var geometry: GraphGeometry {
    GraphGeometry(size: bounds.size, frequencies: eq.frequencyRange, scaleDB: eq.scaleDB)
  }

  private func curveY(_ frequency: Double, _ geometry: GraphGeometry) -> CGFloat {
    geometry.y(gainDB: eq.curve?.responseDB(at: frequency) ?? 0)
  }

  /// Bands outside the plotted range, such as those skipped above Nyquist, sit at the edge.
  private func handlePosition(_ band: Band, _ geometry: GraphGeometry) -> NSPoint {
    let frequency = geometry.frequencies.clamp(band.frequency)
    let y = (geometry.plot.minY...geometry.plot.maxY).clamp(curveY(frequency, geometry))
    return NSPoint(x: geometry.x(frequency: frequency), y: y)
  }

  private func bandIndex(at point: NSPoint) -> Int? {
    let geometry = geometry
    let distances = eq.settings.bands.enumerated().map { index, band in
      let handle = handlePosition(band, geometry)
      return (index, hypot(handle.x - point.x, handle.y - point.y))
    }
    return distances.filter { $0.1 < Interaction.hitRadius }.min { $0.1 < $1.1 }?.0
  }

  // MARK: Drawing

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    let geometry = geometry
    let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    drawFrequencyGrid(geometry)
    context.saveGState()
    context.clip(to: geometry.plot)
    drawZeroLine(context, geometry)
    if let reference = eq.reference { drawReference(reference, context, geometry) }
    drawCurve(context, geometry, isDark: isDark)
    context.restoreGState()
    drawHandles(context, geometry, isDark: isDark)
    if let index = drag?.index ?? hoveredIndex, eq.settings.bands.indices.contains(index) {
      drawTooltip(for: eq.settings.bands[index], geometry)
    }
  }

  private func drawFrequencyGrid(_ geometry: GraphGeometry) {
    let range = geometry.frequencies
    let grid = NSBezierPath()
    for frequency in Style.gridFrequencies where frequency <= range.upperBound {
      let x = geometry.x(frequency: frequency)
      if frequency > range.lowerBound && frequency < range.upperBound {
        grid.move(to: NSPoint(x: x, y: geometry.plot.minY))
        grid.line(to: NSPoint(x: x, y: geometry.plot.maxY))
      }
      let label = frequency < 1000 ? String(Int(frequency)) : "\(Int(frequency / 1000))k"
      drawText(label, centeredAt: x, top: geometry.plot.maxY + Style.labelOffset)
    }
    grid.lineWidth = 0.55
    NSColor.labelColor.withAlphaComponent(0.19).setStroke()
    grid.stroke()
  }

  private func drawZeroLine(_ context: CGContext, _ geometry: GraphGeometry) {
    context.setStrokeColor(NSColor.labelColor.withAlphaComponent(0.35).cgColor)
    context.setLineWidth(0.65)
    context.move(to: CGPoint(x: geometry.plot.minX, y: geometry.plot.midY))
    context.addLine(to: CGPoint(x: geometry.plot.maxX, y: geometry.plot.midY))
    context.strokePath()
  }

  private func responsePath(_ geometry: GraphGeometry, gainDB: (Double) -> Double) -> CGMutablePath
  {
    let path = CGMutablePath()
    for i in 0...Style.curveSamples {
      let frequency = geometry.frequency(atFraction: Double(i) / Double(Style.curveSamples))
      let point = CGPoint(
        x: geometry.x(frequency: frequency), y: geometry.y(gainDB: gainDB(frequency)))
      if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
    }
    return path
  }

  /// The full curve, dashed, while a comparison mutes part of it.
  private func drawReference(_ reference: Plan, _ context: CGContext, _ geometry: GraphGeometry) {
    context.saveGState()
    context.setStrokeColor(NSColor.labelColor.withAlphaComponent(0.63).cgColor)
    context.setLineDash(phase: 0, lengths: Style.referenceDash)
    context.setLineWidth(Style.referenceWidth)
    context.addPath(responsePath(geometry) { reference.responseDB(at: $0) })
    context.strokePath()
    context.restoreGState()
  }

  private func drawCurve(_ context: CGContext, _ geometry: GraphGeometry, isDark: Bool) {
    let curve = responsePath(geometry) { eq.curve?.responseDB(at: $0) ?? 0 }
    let start = Palette.curveStart(dark: isDark)
    let end = Palette.curveEnd(dark: isDark)
    let plot = geometry.plot
    let colorSpace = CGColorSpaceCreateDeviceRGB()

    let area = curve.mutableCopy()!
    area.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY))
    area.addLine(to: CGPoint(x: plot.minX, y: plot.maxY))
    area.closeSubpath()
    let fill = isDark ? NSColor.white.withAlphaComponent(0.10) : start.withAlphaComponent(0.17)
    let fade = CGGradient(
      colorsSpace: colorSpace,
      colors: [fill.cgColor, fill.withAlphaComponent(0).cgColor] as CFArray,
      locations: [0, 1])!
    context.saveGState()
    context.addPath(area)
    context.clip()
    context.drawLinearGradient(
      fade, start: CGPoint(x: 0, y: plot.minY), end: CGPoint(x: 0, y: plot.maxY), options: [])
    context.restoreGState()

    let ink = CGGradient(
      colorsSpace: colorSpace, colors: [start.cgColor, start.cgColor, end.cgColor] as CFArray,
      locations: [0, 0.6, 1])!
    context.saveGState()
    context.addPath(curve)
    context.setLineWidth(Style.curveWidth)
    context.setLineJoin(.round)
    context.replacePathWithStrokedPath()
    context.clip()
    context.drawLinearGradient(
      ink, start: CGPoint(x: plot.minX, y: 0), end: CGPoint(x: plot.maxX, y: 0), options: [])
    context.restoreGState()
  }

  /// Draws the selected handle last, so it stays on top.
  private func drawHandles(_ context: CGContext, _ geometry: GraphGeometry, isDark: Bool) {
    let active = Palette.curveStart(dark: isDark)
    let center: NSColor = isDark ? .black : .white
    let bands = eq.settings.bands
    let selected = eq.selectedIndex.flatMap { bands.indices.contains($0) ? $0 : nil }
    let order = bands.indices.filter { $0 != selected } + (selected.map { [$0] } ?? [])
    for index in order {
      let band = bands[index]
      let isSelected = index == eq.selectedIndex
      let point = handlePosition(band, geometry)
      let radius = isSelected ? Style.selectedHandleRadius : Style.handleRadius
      let circle = NSRect(
        x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius)
      let color = band.isEnabled && eq.isAudible(.personalEQ) ? active : NSColor.systemGray
      if isSelected {
        context.setFillColor(color.withAlphaComponent(0.24).cgColor)
        context.fillEllipse(in: circle.insetBy(dx: -Style.selectionHalo, dy: -Style.selectionHalo))
      }
      context.setFillColor((isSelected ? color : center).cgColor)
      context.fillEllipse(in: circle)
      context.setStrokeColor((isSelected ? center : color).cgColor)
      context.setLineWidth(Style.handleStroke)
      context.strokeEllipse(in: circle)
    }
  }

  private func drawTooltip(for band: Band, _ geometry: GraphGeometry) {
    let point = handlePosition(band, geometry)
    let gain = band.kind.hasGain ? String(format: "  %+.1f dB", band.gainDB) : ""
    let text = String(format: "%.0f Hz%@  Q %.2f", band.frequency, gain, band.q)
    let top = point.y + (point.y < Style.tooltipFlipHeight ? 19 : -32)
    drawText(text, centeredAt: point.x, top: top, asTooltip: true)
  }

  private func drawText(
    _ text: String, centeredAt x: CGFloat, top: CGFloat, asTooltip: Bool = false
  ) {
    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(
        ofSize: asTooltip ? 11 : 10.5, weight: asTooltip ? .medium : .regular),
      .foregroundColor: asTooltip ? NSColor.white : NSColor.labelColor.withAlphaComponent(0.84),
    ]
    let string = text as NSString
    let size = string.size(withAttributes: attributes)
    let left = max(
      Style.tooltipMargin, min(bounds.width - size.width - Style.tooltipMargin, x - size.width / 2))
    if asTooltip {
      NSColor(calibratedWhite: 0.1, alpha: 0.89).setFill()
      let background = NSRect(
        x: left - 6, y: top - 4, width: size.width + 12, height: size.height + 8)
      NSBezierPath(roundedRect: background, xRadius: 8, yRadius: 8).fill()
    }
    string.draw(at: NSPoint(x: left, y: top), withAttributes: attributes)
  }

  // MARK: Mouse and keyboard

  private func location(of event: NSEvent) -> NSPoint { convert(event.locationInWindow, from: nil) }

  override func menu(for event: NSEvent) -> NSMenu? {
    let point = location(of: event)
    if let index = bandIndex(at: point) { return model.bandMenu(at: index) }
    let geometry = geometry
    guard geometry.plot.contains(point) else { return nil }
    return model.graphMenu(
      frequency: geometry.frequency(x: point.x), levelDB: geometry.gainDB(y: point.y))
  }

  override func mouseMoved(with event: NSEvent) {
    hoveredIndex = bandIndex(at: location(of: event))
    needsDisplay = true
  }

  override func mouseExited(with event: NSEvent) {
    hoveredIndex = nil
    needsDisplay = true
  }

  /// Selects the band under the pointer, or adds one on a double-click in empty space.
  override func mouseDown(with event: NSEvent) {
    window?.makeFirstResponder(self)
    let point = location(of: event)
    let geometry = geometry
    if let index = bandIndex(at: point) {
      eq.selectedIndex = index
    } else if event.clickCount == 2, geometry.plot.contains(point), eq.canAddBand {
      eq.addBand(at: geometry.frequency(x: point.x), levelDB: geometry.gainDB(y: point.y))
    } else {
      eq.selectedIndex = nil
      return
    }
    if let index = eq.selectedIndex, let band = eq.selectedBand {
      drag = Drag(index: index, start: point, band: band)
      needsDisplay = true
    }
  }

  override func mouseDragged(with event: NSEvent) {
    guard let drag else { return }
    let point = location(of: event)
    let geometry = geometry
    let band = drag.band
    let frequency = geometry.frequency(
      x: geometry.x(frequency: band.frequency) + point.x - drag.start.x)
    // A shelf's curve crosses its center at half its gain, so it moves twice as far.
    let gainScale = band.kind == .peak ? 1.0 : 2.0
    let gain =
      band.gainDB + (geometry.gainDB(y: point.y) - geometry.gainDB(y: drag.start.y)) * gainScale
    eq.editBand(at: drag.index) {
      $0.frequency = frequency
      if band.kind.hasGain { $0.gainDB = Band.gainRange.clamp(gain.rounded(toPlaces: 1)) }
    }
  }

  override func mouseUp(with event: NSEvent) {
    drag = nil
    hoveredIndex = bandIndex(at: location(of: event))
    needsDisplay = true
  }

  override func scrollWheel(with event: NSEvent) {
    guard let index = bandIndex(at: location(of: event)) else { return }
    eq.selectedIndex = index
    let rate =
      event.hasPreciseScrollingDeltas
      ? Interaction.preciseScrollQRate : Interaction.wheelScrollQRate
    let factor = exp(event.scrollingDeltaY * rate)
    eq.editBand(at: index) { $0.q = Band.qRange.clamp(($0.q * factor).rounded(toPlaces: 2)) }
  }

  /// Arrows move the selected band by a fraction of an octave or a tenth of a
  /// decibel. Shift moves in larger steps.
  override func keyDown(with event: NSEvent) {
    guard let index = eq.selectedIndex else { return super.keyDown(with: event) }
    let coarse = event.modifierFlags.contains(.shift)
    let octaves =
      coarse ? Interaction.coarseFrequencyStepOctaves : Interaction.fineFrequencyStepOctaves
    let gainStep = coarse ? Interaction.coarseGainStepDB : Interaction.fineGainStepDB
    let range = eq.frequencyRange
    switch Int(event.keyCode) {
    case kVK_Escape: eq.selectedIndex = nil
    case kVK_Delete, kVK_ForwardDelete: eq.removeSelectedBand()
    case kVK_LeftArrow, kVK_RightArrow:
      let direction = Int(event.keyCode) == kVK_LeftArrow ? -1.0 : 1.0
      eq.editBand(at: index) {
        $0.frequency = range.clamp(($0.frequency * pow(2, direction * octaves)).rounded())
      }
    case kVK_DownArrow, kVK_UpArrow:
      let direction = Int(event.keyCode) == kVK_DownArrow ? -1.0 : 1.0
      eq.editBand(at: index) {
        if $0.kind.hasGain {
          $0.gainDB = Band.gainRange.clamp(($0.gainDB + direction * gainStep).rounded(toPlaces: 1))
        }
      }
    default: super.keyDown(with: event)
    }
  }
}
