import AppKit
import XCTest

@testable import VolumeControl

final class LayoutTests: XCTestCase {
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
