import XCTest
@testable import PotteryKit

final class EditsTests: XCTestCase {
  func testInsideSizesLandOnTarget() {
    var d = PotLayer.default
    d.setInside(.rim, 7.2)
    XCTAssertEqual(Geometry.compute(d).inRimR * 2, 7.2, accuracy: 1e-3)
    d.setInside(.depth, 8)
    XCTAssertEqual(Geometry.compute(d).depth, 8, accuracy: 1e-3)
    d.setMaxRadius(5)
    XCTAssertEqual(Geometry.compute(d).maxR, 5, accuracy: 1e-3)
  }

  func testAddAndRemovePoints() {
    var d = PotLayer.default
    let before = Geometry.compute(d).brimVol
    let i = d.addPointInBiggestGap()
    XCTAssertNotNil(i)
    XCTAssertEqual(d.pts.count, 5)
    XCTAssertEqual(Geometry.compute(d).brimVol, before, accuracy: 0.5) // splitting keeps the shape
    while d.canAddPoint { d.addPointInBiggestGap() }
    XCTAssertEqual(d.pts.count, PotLayer.maxWallPoints + 2)
    d.removePoint(1)
    XCTAssertEqual(d.pts.count, PotLayer.maxWallPoints + 1)
    d.removePoint(0) // base can't be removed
    XCTAssertEqual(d.pts.count, PotLayer.maxWallPoints + 1)
  }

  func testPointModes() {
    var d = PotLayer.default
    d.setPointMode(1, .straight)
    XCTAssertEqual(d.pointMode(1), .straight)
    d.setPointMode(1, .smooth)
    XCTAssertEqual(d.pointMode(1), .smooth)
    d.moveHandle(1, .hout, x: d.pts[1].x + 1, y: d.pts[1].y + 1)
    let p = d.pts[1]
    XCTAssertEqual(p.hin.dx / p.hin.length, -p.hout.dx / p.hout.length, accuracy: 1e-9) // still in line
  }

  func testFormatting() {
    XCTAssertEqual(Format.fx(2.25), "2.3")
    XCTAssertEqual(Format.fx(-0.04), "0.0")
    XCTAssertEqual(Format.weight(453.592, .lb), "1.00 lbs")
  }
}
