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
      let design = try XCTUnwrap(PotLayer.sanitize(c["design"]), label)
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
    let design = Design.default, d = design.layers[0]
    let json = try PotFile(design).json()
    let file = try XCTUnwrap(Design.fromJSON(json))
    XCTAssertEqual(file.name, design.name)
    XCTAssertEqual(file.layers.count, 1)
    let back = file.layers[0]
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
    XCTAssertEqual(d?.name, "Old")
    XCTAssertEqual(d?.layers.count, 1)
    XCTAssertEqual(d?.layers[0].name, "")
    XCTAssertEqual(d?.layers[0].pts[0].y, 0)
    XCTAssertNotEqual(d?.layers[0].pts[0].hout, .zero)
    XCTAssertNil(Design.sanitize(["pts": [["x": 3, "y": 0]]] as [String: Any]))
  }

  func testTrimOutline() throws {
    var d = PotLayer.default
    func one(_ l: PotLayer) -> Design { Design(name: "x", layers: [l]) }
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
    let data = try JSONEncoder().encode(PotData(one(d)))
    let back = try JSONDecoder().decode(PotData.self, from: data).design(named: "x").layers[0]
    XCTAssertEqual(back.trimPts.count, d.trimPts.count)

    // switching off keeps the outline, and switching on brings the same one back
    let drawn = d.trimPts
    d.removeTrimOutline()
    XCTAssertFalse(d.hasTrimOutline)
    XCTAssertEqual(Geometry.compute(d).trimVol, 0)
    XCTAssertFalse(Geometry.rawClay(d, Geometry.compute(d)).fromOutline)
    let off = try JSONDecoder().decode(PotData.self, from: try JSONEncoder().encode(PotData(one(d)))).design(named: "x").layers[0]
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

  /// Whole design files, old and with layers, read the same way as on the website.
  func testFilesMatchWebsite() throws {
    let data = try Data(contentsOf: Self.fixturesURL)
    let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let files = try XCTUnwrap(root["files"] as? [[String: Any]])
    XCTAssertGreaterThanOrEqual(files.count, 3)
    for f in files {
      let label = f["label"] as? String ?? "?"
      let d = try XCTUnwrap(Design.sanitize(f["file"]), label)
      let exp = try XCTUnwrap(f["expected"] as? [String: Any], label)
      XCTAssertEqual(d.name, exp["name"] as? String, label)
      let layers = try XCTUnwrap(exp["layers"] as? [[String: Any]], label)
      XCTAssertEqual(d.layers.count, layers.count, label)
      let totals = d.totals()
      for (i, e) in layers.enumerated() where i < d.layers.count {
        let l = d.layers[i]
        XCTAssertEqual(l.displayName(i), e["name"] as? String, "\(label) layer \(i)")
        XCTAssertEqual(l.hidden, e["hidden"] as? Bool, "\(label) layer \(i)")
        XCTAssertEqual(l.upsideDown, e["upsideDown"] as? Bool, "\(label) layer \(i)")
        XCTAssertEqual(l.lift, Self.number(e["lift"]) ?? -1, accuracy: 1e-12, "\(label) layer \(i)")
        for (k, v) in [("brimVol", totals.layers[i].r.brimVol), ("rawClayTotal", totals.layers[i].clay), ("wall", l.wall)] {
          let ev = try XCTUnwrap(Self.number(e[k]), "\(label) layer \(i): \(k)")
          XCTAssertEqual(v, ev, accuracy: max(1e-9, abs(ev) * 1e-9), "\(label) layer \(i): \(k)")
        }
      }
    }
  }

  func testLayersSurviveTheDatabaseFormat() throws {
    // one plain layer: stored exactly as before layers (version 2, no list)
    let plain = String(decoding: try JSONEncoder().encode(PotData(.default)), as: UTF8.self)
    XCTAssertFalse(plain.contains("layers"))
    XCTAssertTrue(plain.contains("\"version\":2"))

    var d = Design.default
    d.name = "Nesting bowls"
    var small = d.layers[0].newLayer()
    small.name = "Small"; small.wall = 0.4; small.addTrimOutline()
    var tiny = small.newLayer()
    tiny.hidden = true; tiny.shrink = 8
    d.layers += [small, tiny]

    let data = try JSONEncoder().encode(PotData(d))
    let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    XCTAssertEqual(GeometryTests.number(json["version"]), 3)
    XCTAssertEqual((json["layers"] as? [Any])?.count, 3)
    XCTAssertEqual((json["pts"] as? [Any])?.count, d.layers[0].pts.count) // first layer mirrored at the top

    let back = try JSONDecoder().decode(PotData.self, from: data).design(named: d.name)
    XCTAssertEqual(back.layers.count, 3)
    XCTAssertEqual(back.layers.map { $0.name }, ["", "Small", ""])
    XCTAssertEqual(back.layers.map { $0.hidden }, [false, false, true])
    XCTAssertEqual(back.layers[1].wall, 0.4, accuracy: 1e-12)
    XCTAssertTrue(back.layers[1].hasTrimOutline)
    XCTAssertEqual(back.layers[2].shrink, 8, accuracy: 1e-12)
    XCTAssertEqual(back.layers[2].displayName(2), "Layer 3")

    // upside down: saved per layer, nothing else changes
    var turned = back
    turned.layers[1].upsideDown = true
    let tdata = try JSONEncoder().encode(PotData(turned))
    let tjson = try XCTUnwrap(JSONSerialization.jsonObject(with: tdata) as? [String: Any])
    let tl = try XCTUnwrap(tjson["layers"] as? [[String: Any]])
    XCTAssertEqual(tl[1]["upsideDown"] as? Bool, true)
    XCTAssertNil(tl[0]["upsideDown"])
    XCTAssertNil(tjson["upsideDown"])
    let tback = try JSONDecoder().decode(PotData.self, from: tdata).design(named: d.name)
    XCTAssertEqual(tback.layers.map { $0.upsideDown }, [false, true, false])
    XCTAssertEqual(tback.totals().layers[1].r.brimVol, back.totals().layers[1].r.brimVol, accuracy: 1e-12)
    XCTAssertFalse(tback.layers[1].newLayer().upsideDown)
    var one = Design.default
    one.layers[0].upsideDown = true
    XCTAssertTrue(one.needsLayers)

    // lift: saved per layer, left out at 0
    var lifted = back
    lifted.layers[1].setLift(4.5)
    let ldata = try JSONEncoder().encode(PotData(lifted))
    let ljson = try XCTUnwrap(JSONSerialization.jsonObject(with: ldata) as? [String: Any])
    let ll = try XCTUnwrap(ljson["layers"] as? [[String: Any]])
    XCTAssertEqual(GeometryTests.number(ll[1]["lift"]), 4.5)
    XCTAssertNil(ll[0]["lift"])
    XCTAssertNil(ljson["lift"])
    XCTAssertEqual(try JSONDecoder().decode(PotData.self, from: ldata).design(named: d.name).layers[1].lift, 4.5, accuracy: 1e-12)
    var low = Design.default
    low.layers[0].setLift(-3)
    XCTAssertEqual(low.layers[0].lift, -3)
    XCTAssertTrue(low.needsLayers)
    let lowBack = try JSONDecoder().decode(PotData.self, from: JSONEncoder().encode(PotData(low))).design(named: "x")
    XCTAssertEqual(lowBack.layers[0].lift, -3, accuracy: 1e-12)

    let t = back.totals()
    XCTAssertLessThan(t.layers[1].r.brimVol, t.layers[0].r.brimVol)
    XCTAssertEqual(t.clay, t.layers.reduce(0) { $0 + $1.clay }, accuracy: 1e-9)
  }
}
