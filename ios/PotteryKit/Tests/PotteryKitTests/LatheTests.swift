import XCTest
@testable import PotteryKit

final class LatheTests: XCTestCase {
  func testSectionLoopClosesOnTheCentreLine() {
    let r = Geometry.compute(PotLayer.default)
    let loop = Lathe.sectionLoop(r)
    XCTAssertTrue(r.ok)
    XCTAssertEqual(loop.first, P(x: 0, y: 0))
    XCTAssertEqual(loop.last?.x, 0)
    XCTAssertEqual(loop.last?.y ?? 0, PotLayer.default.floor, accuracy: 1e-9)
  }

  func testMeshNormalsPointOutOfTheClay() {
    // a plain cylinder wall from radius 4 to 5: the outside faces out, the inside faces in
    let loop = [P(x: 0, y: 0), P(x: 5, y: 0), P(x: 5, y: 10), P(x: 4, y: 10), P(x: 4, y: 1), P(x: 0, y: 1)]
    let m = Lathe.mesh(loop, from: 0, to: 2 * .pi, steps: 8)
    XCTAssertEqual(m.vertexCount, (loop.count - 1) * 8 * 6)
    for v in 0..<m.vertexCount {
      let x = Double(m.positions[3 * v]), y = Double(m.positions[3 * v + 1]), z = Double(m.positions[3 * v + 2])
      let nx = Double(m.normals[3 * v]), nz = Double(m.normals[3 * v + 2])
      let r = hypot(x, z), radial = r > 1e-6 ? (nx * x + nz * z) / r : 0
      if abs(r - 5) < 1e-4, y > 0.01, y < 9.99 { XCTAssertGreaterThan(radial, 0.99) }
      if abs(r - 4) < 1e-4, y > 1.01, y < 9.99 { XCTAssertLessThan(radial, -0.99) }
    }
  }

  func testUpsideDownLoopStillFacesOut() {
    let loop = [P(x: 0, y: 0), P(x: 5, y: 0), P(x: 5, y: 10), P(x: 4, y: 10), P(x: 4, y: 1), P(x: 0, y: 1)]
    let f = Lathe.flipped(loop, height: 10)
    XCTAssertEqual(f.first?.y ?? -1, 9, accuracy: 1e-12)
    XCTAssertEqual(f.last?.y ?? -1, 10, accuracy: 1e-12)
    let m = Lathe.mesh(f, from: 0, to: 2 * .pi, steps: 8)
    for v in 0..<m.vertexCount {
      let x = Double(m.positions[3 * v]), y = Double(m.positions[3 * v + 1]), z = Double(m.positions[3 * v + 2])
      let nx = Double(m.normals[3 * v]), ny = Double(m.normals[3 * v + 1]), nz = Double(m.normals[3 * v + 2])
      let r = hypot(x, z), radial = r > 1e-6 ? (nx * x + nz * z) / r : 0
      if abs(r - 5) < 1e-4, y > 0.01, y < 9.99 { XCTAssertGreaterThan(radial, 0.99) }
      if abs(r - 4) < 1e-4, y > 0.01, y < 8.99 { XCTAssertLessThan(radial, -0.99) }
      if abs(y - 10) < 1e-6, r > 0.01, r < 4.99 { XCTAssertGreaterThan(ny, 0.99) } // the base, now on top
    }
  }

  func testTrimSectionLoopIsClosedAndOutsideTheWall() {
    var l = PotLayer.default
    XCTAssertTrue(Lathe.trimSectionLoop(Geometry.compute(l)).isEmpty)
    l.addTrimOutline()
    let loop = Lathe.trimSectionLoop(Geometry.compute(l))
    XCTAssertGreaterThan(loop.count, 3)
    XCTAssertEqual(loop.first, loop.last)
    XCTAssertGreaterThan(Geometry.signedLoopVolume(loop), 0) // runs up the outside, like sectionLoop
    l.removeTrimOutline()
    XCTAssertTrue(Lathe.trimSectionLoop(Geometry.compute(l)).isEmpty)
  }
}
