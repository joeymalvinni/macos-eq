import SwiftUI

/// The live output spectrum behind the response graph. It redraws on its own
/// schedule, so the interactive graph never redraws at the spectrum's rate.
struct SpectrumTrace: View {
  static let frameInterval = Duration.seconds(1.0 / 30)
  static let reducedMotionInterval = Duration.milliseconds(100)
  /// Full scale reaches this fraction of the plot height.
  static let heightFraction: CGFloat = 0.91

  let model: AppModel
  @State private var levels: [Float] = []
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Canvas { context, size in
      guard levels.count > 1, levels.contains(where: { $0 > 0 }) else { return }
      let plot = GraphGeometry.plotRect(in: size)
      var trace = smoothPath(through: points(in: plot))
      context.stroke(trace, with: .color(.primary.opacity(0.43)), lineWidth: 1.1)
      trace.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY))
      trace.addLine(to: CGPoint(x: plot.minX, y: plot.maxY))
      trace.closeSubpath()
      context.fill(
        trace,
        with: .linearGradient(
          Gradient(colors: [.primary.opacity(0.28), .primary.opacity(0.07)]),
          startPoint: CGPoint(x: 0, y: plot.minY), endPoint: CGPoint(x: 0, y: plot.maxY)))
    }
    .task(id: reduceMotion) {
      let interval = reduceMotion ? Self.reducedMotionInterval : Self.frameInterval
      while !Task.isCancelled {
        let next = model.spectrumLevels()
        if levels != next { levels = next }
        try? await Task.sleep(for: interval)
      }
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }

  private func points(in plot: CGRect) -> [CGPoint] {
    levels.enumerated().map { index, level in
      CGPoint(
        x: plot.minX + plot.width * CGFloat(index) / CGFloat(levels.count - 1),
        y: plot.maxY - plot.height * CGFloat(level) * Self.heightFraction)
    }
  }

  /// Quadratic segments through the midpoints between neighbors.
  private func smoothPath(through points: [CGPoint]) -> Path {
    var path = Path()
    path.move(to: points[0])
    for (previous, point) in zip(points, points.dropFirst()) {
      path.addQuadCurve(
        to: CGPoint(x: (previous.x + point.x) / 2, y: (previous.y + point.y) / 2), control: previous
      )
    }
    path.addLine(to: points[points.count - 1])
    return path
  }
}
