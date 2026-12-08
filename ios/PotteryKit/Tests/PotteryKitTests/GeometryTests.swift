import XCTest
@testable import PotteryKit

/// Checks the Swift calculator against shared/fixtures/geometry.json, which the website
/// generates from web/src/geometry.js. Both apps must give the same numbers.
final class GeometryTests: XCTestCase {
  static let fixturesURL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("shared/fixtures/geometry.json")

  func testMatchesWebsite() throws {
    let data = try Data(contentsOf: Self.fixturesURL)
    let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let cases = try XCTUnwrap(root["cases"] as? [[String: Any]])
    XCTAssertGreaterThanOrEqual(cases.count, 10)
    for c in cases {
      let label = c["label"] as? String ?? "?"
      let design = try XCTUnwrap(Design.sanitize(c["design"]), label)
      let exp = try XCTUnwrap(c["expected"] as? [String: Any], label)
      let r = Geometry.compute(design)
      let clay = Geometry.rawClay(design, r)
      XCTAssertEqual(r.ok, exp["ok"] as? Bool, label)
      XCTAssertEqual(Double(r.warnings.count), Self.number(exp["warnings"]), label)
      let actual: [String: Double] = [
        "H": r.H, "maxR": r.maxR, "maxY": r.maxY, "depth": r.depth,
        "inRimR": r.inRimR, "inMaxR": r.inMaxR, "inFloorR": r.inFloorR,
        "brimVol": r.brimVol, "fillVol": r.fillVol, "clay": r.clay,
        "rawClayInPot": clay.inPot, "rawClayTotal": clay.total,
        "trimVol": r.trimVol, "rawClayTrimmed": clay.trimmed,
      ]
      for (k, v) in actual {
        let e = try XCTUnwrap(Self.number(exp[k]), "\(label): \(k) missing")
        XCTAssertEqual(v, e, accuracy: max(1e-9, abs(e) * 1e-9), "\(label): \(k)")
      }
    }
  }

  static func number(_ v: Any?) -> Double? {
    switch v {
    case let d as Double: return d
    case let i as Int: return Double(i)
    case let n as NSNumber: return n.doubleValue
    default: return nil
    }
  }

  func testPotFileRoundTrip() throws {
    let d = Design.default
    let json = try PotFile(d).json()
    let back = try XCTUnwrap(Design.fromJSON(json))
    XCTAssertEqual(back.name, d.name)
    XCTAssertEqual(back.pts.count, d.pts.count)
    // Linux's JSON parser can be off in the last bit, so compare closely rather than exactly.
    for (a, b) in zip(back.pts, d.pts) {
      for (x, y) in [(a.x, b.x), (a.y, b.y), (a.hin.dx, b.hin.dx), (a.hin.dy, b.hin.dy), (a.hout.dx, b.hout.dx), (a.hout.dy, b.hout.dy)] {
        XCTAssertEqual(x, y, accuracy: 1e-12)
      }
      XCTAssertEqual(a.type, b.type)
    }
    XCTAssertEqual(Geometry.compute(back).brimVol, Geometry.compute(d).brimVol, accuracy: 1e-9)
  }

  func testOldFilesGetHandles() {
    let d = Design.sanitize(["name": "Old", "pts": [["x": 3, "y": 1], ["x": 4, "y": 8]]] as [String: Any])
    XCTAssertEqual(d?.pts[0].y, 0)
    XCTAssertNotEqual(d?.pts[0].hout, .zero)
    XCTAssertNil(Design.sanitize(["pts": [["x": 3, "y": 0]]] as [String: Any]))
  }

  func testTrimOutline() throws {
    var d = Design.default
    XCTAssertFalse(Geometry.rawClay(d, Geometry.compute(d)).fromOutline)
    d.addTrimOutline()
    XCTAssertTrue(d.hasTrimOutline)
    let r = Geometry.compute(d), clay = Geometry.rawClay(d, r)
    XCTAssertTrue(clay.fromOutline)
    XCTAssertGreaterThan(r.trimVol, 0)
    d.trim = 90 // ignored while there is an outline
    XCTAssertEqual(Geometry.rawClay(d, Geometry.compute(d)).total, clay.total, accuracy: 1e-9)

    // the end stays on the wall when the wall moves
    d.setHeight(14)
    d.attachTrim()
    let end = d.trimPts.last!
    XCTAssertLessThan(Geometry.nearestOnProfile(Geometry.sampleOuter(d.pts), P(x: end.x, y: end.y)).d, 1e-9)

    // kept through the database format; left out when there is none
    let data = try JSONEncoder().encode(PotData(d))
    let back = try JSONDecoder().decode(PotData.self, from: data).design(named: "x")
    XCTAssertEqual(back.trimPts.count, d.trimPts.count)

    // switching off keeps the outline, and switching on brings the same one back
    let drawn = d.trimPts
    d.removeTrimOutline()
    XCTAssertFalse(d.hasTrimOutline)
    XCTAssertEqual(Geometry.compute(d).trimVol, 0)
    XCTAssertFalse(Geometry.rawClay(d, Geometry.compute(d)).fromOutline)
    let off = try JSONDecoder().decode(PotData.self, from: try JSONEncoder().encode(PotData(d))).design(named: "x")
    XCTAssertTrue(off.trimOff)
    XCTAssertEqual(off.trimPts.count, drawn.count)
    d.addTrimOutline()
    XCTAssertTrue(d.hasTrimOutline)
    XCTAssertEqual(d.trimPts.count, drawn.count)
    for (a, b) in zip(d.trimPts, drawn) {
      XCTAssertEqual(a.x, b.x, accuracy: 1e-9); XCTAssertEqual(a.y, b.y, accuracy: 1e-9)
    }

    let plain = String(decoding: try JSONEncoder().encode(PotData(Design.default)), as: UTF8.self)
    XCTAssertFalse(plain.contains("trimPts"))
  }
}
