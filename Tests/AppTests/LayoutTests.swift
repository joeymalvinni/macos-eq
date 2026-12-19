import AppKit
import SwiftUI
import XCTest

@testable import VolumeControl

final class LayoutTests: XCTestCase {
  @MainActor func testBoostSliderHasNoTickMarksAndRoundsToWholePercent() throws {
    _ = NSApplication.shared
    let model = AppModel(audio: FakeAudioSystem(), defaults: nil)
    let host = NSHostingView(rootView: BoostControl(model: model).popover.fixedSize())
    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: .borderless,
      backing: .buffered, defer: false)
    window.contentView = host
    window.layoutIfNeeded()

    func findSlider(in view: NSView) -> NSSlider? {
      if let slider = view as? NSSlider { return slider }
      return view.subviews.lazy.compactMap { findSlider(in: $0) }.first
    }
    let slider = try XCTUnwrap(findSlider(in: host))
    XCTAssertEqual(slider.numberOfTickMarks, 0)
    // SwiftUI can normalize the native slider's range to 0...1.
    let fraction = (123.7 - 100) / 400
    slider.doubleValue = slider.minValue + fraction * (slider.maxValue - slider.minValue)
    slider.sendAction(slider.action, to: slider.target)
    XCTAssertEqual(model.eq.boostPercent, 124)
  }

  func testGraphGeometryRoundTrips() {
    let geometry = GraphGeometry(
      size: CGSize(width: 436, height: 171), frequencies: 20...20000, scaleDB: 12)
    XCTAssertEqual(geometry.x(frequency: 20), geometry.plot.minX)
    XCTAssertEqual(geometry.x(frequency: 20000), geometry.plot.maxX, accuracy: 1e-9)
    XCTAssertEqual(geometry.frequency(x: geometry.x(frequency: 1000)), 1000)
    XCTAssertEqual(geometry.frequency(x: -100), 20, "clamped to the axis")
    XCTAssertEqual(geometry.y(gainDB: 0), geometry.plot.midY)
    XCTAssertEqual(geometry.y(gainDB: 12), geometry.plot.minY, accuracy: 1e-9)
    XCTAssertEqual(geometry.gainDB(y: geometry.y(gainDB: -7.5)), -7.5, accuracy: 1e-9)
  }

  func testPanelSitsBelowTheStatusItemInsideTheScreen() {
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let visible = CGRect(x: 0, y: 0, width: 1512, height: 949)
    let size = CGSize(width: 480, height: 400)
    let item = CGRect(x: 1300, y: 949, width: 32, height: 33)
    let frame = PanelPlacement.frame(
      size: size, itemFrame: item, screenFrame: screen, visibleFrame: visible)
    XCTAssertEqual(frame.maxX, visible.maxX - PanelPlacement.screenMargin)
    XCTAssertEqual(frame.maxY, item.minY - PanelPlacement.gap)

    let centered = PanelPlacement.frame(
      size: size, itemFrame: CGRect(x: 700, y: 949, width: 32, height: 33), screenFrame: screen,
      visibleFrame: visible)
    XCTAssertEqual(centered.midX, 716)

    let unknown = PanelPlacement.frame(
      size: size, itemFrame: nil, screenFrame: screen, visibleFrame: visible)
    XCTAssertEqual(unknown.maxX, visible.maxX - PanelPlacement.fallbackRightInset)
    XCTAssertEqual(unknown.maxY, visible.maxY - PanelPlacement.gap)
  }
}
