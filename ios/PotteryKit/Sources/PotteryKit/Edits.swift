import Foundation

/// Shape edits, ported from web/src/editor.js. All values are fired cm.
public enum PointMode: String, CaseIterable, Sendable { case smooth, sharp, straight }
public enum InsideSize: Sendable { case rim, max, floor, depth }

extension PotLayer {
  /// Overall height: the highest point of the wall, which needn't be the rim.
  public var height: Double { Geometry.maxHeight(pts) }

  public mutating func setHeight(_ h: Double) {
    let H = height
    if h <= 0 || H <= 0 { return }
    let f = h / H
    for i in pts.indices { pts[i].y *= f; pts[i].hin.dy *= f; pts[i].hout.dy *= f }
  }

  private mutating func scaleX(_ i: Int, _ f: Double) { pts[i].x *= f; pts[i].hin.dx *= f; pts[i].hout.dx *= f }

  public mutating func setMaxRadius(_ R: Double) {
    let n = pts.count
    if R <= 0 { return }
    let endMax = max(pts[0].x, pts[n - 1].x)
    if n <= 2 || R <= endMax + 0.02 {
      let f = R / Geometry.maxRadius(pts)
      for i in pts.indices { scaleX(i, f) }
      return
    }
    for _ in 0..<40 {
      let m = Geometry.maxRadius(pts)
      if abs(m - R) < 1e-4 { break }
      let f = R / m
      for i in 1..<(n - 1) { scaleX(i, f) }
    }
  }

  public mutating func setRimDiameter(_ d: Double) { pts[pts.count - 1].x = max(0, d / 2) }
  public mutating func setBaseDiameter(_ d: Double) { pts[0].x = d / 2 }

  // Inside sizes depend on the wall in a way that is nearly, but not exactly, an offset,
  // so nudge the matching outside size until the inside one lands on target.
  public mutating func setInside(_ kind: InsideSize, _ target: Double) {
    for _ in 0..<8 {
      let r = Geometry.compute(self)
      if !r.ok { return }
      let cur: Double
      switch kind {
      case .rim: cur = r.inRimR * 2
      case .max: cur = r.inMaxR * 2
      case .floor: cur = r.inFloorR * 2
      case .depth: cur = r.depth
      }
      let d = target - cur
      if abs(d) < 1e-4 { break }
      switch kind {
      case .rim: pts[pts.count - 1].x = max(0, pts[pts.count - 1].x + d / 2)
      case .floor: pts[0].x = max(0.3, pts[0].x + d / 2)
      case .max: setMaxRadius(r.maxR + d / 2)
      case .depth: setHeight(max(floor + 0.2, r.H + d))
      }
    }
  }

  /// Which outline an edit applies to: the pot's wall, or the trim outline.
  public enum Line: Sendable, Equatable { case wall, trim }

  static func path(_ line: Line) -> WritableKeyPath<PotLayer, [Anchor]> { line == .wall ? \PotLayer.pts : \PotLayer.trimPts }
  /// The anchors of an outline; none for the trim outline while it's switched off.
  public func anchors(_ line: Line) -> [Anchor] { line == .trim && !hasTrimOutline ? [] : self[keyPath: PotLayer.path(line)] }
  public static func maxAnchors(_ line: Line) -> Int { line == .wall ? maxWallPoints + 2 : maxTrimPoints }

  public mutating func movePoint(_ i: Int, x: Double, y: Double) {
    // Points go anywhere above the base line; the rim may reach the axis to close the form.
    // Only the base corner stays on the ground and away from the axis.
    if i == 0 { pts[i].x = max(0.3, x); pts[i].y = 0 }
    else { pts[i].x = max(0, x); pts[i].y = max(0, y) }
  }

  /// The trim outline starts on the base line outside the base corner and ends on the wall.
  public mutating func moveTrimPoint(_ i: Int, x: Double, y: Double) {
    guard trimPts.indices.contains(i) else { return }
    if i == 0 { trimPts[i].x = max(pts[0].x, x); trimPts[i].y = 0 }
    else if i == trimPts.count - 1 {
      let q = Geometry.nearestOnProfile(Geometry.sampleOuter(pts), P(x: x, y: y))
      trimPts[i].x = q.x; trimPts[i].y = q.y
    } else { trimPts[i].x = max(0, x); trimPts[i].y = max(0, y) }
  }

  public mutating func movePoint(_ i: Int, x: Double, y: Double, line: Line) {
    if line == .wall { movePoint(i, x: x, y: y) } else { moveTrimPoint(i, x: x, y: y) }
  }

  /// Keeps the trim outline attached after any edit: its start on the base line outside
  /// the base corner, its end on the outer wall.
  public mutating func attachTrim() {
    guard hasTrimOutline else { return }
    let n = trimPts.count
    trimPts[0].y = 0
    trimPts[0].x = max(trimPts[0].x, pts[0].x)
    let q = Geometry.nearestOnProfile(Geometry.sampleOuter(pts), P(x: trimPts[n - 1].x, y: trimPts[n - 1].y))
    trimPts[n - 1].x = q.x; trimPts[n - 1].y = q.y
  }

  /// Switches the trim outline on: the one drawn before, or a starting one.
  public mutating func addTrimOutline() {
    trimOff = false
    if !hasDrawnTrimOutline { trimPts = Geometry.defaultTrimOutline(self) }
    attachTrim()
  }

  /// Switches the trim outline off, keeping it for when it's switched on again.
  public mutating func removeTrimOutline() { trimOff = true }

  public enum Side: Sendable { case hin, hout }

  public mutating func moveHandle(_ i: Int, _ side: Side, x: Double, y: Double, breakSmooth: Bool = false, line: Line = .wall) {
    let k = PotLayer.path(line)
    var a = self[keyPath: k]
    defer { self[keyPath: k] = a }
    let h = Handle(dx: x - a[i].x, dy: y - a[i].y)
    if side == .hin { a[i].hin = h } else { a[i].hout = h }
    if breakSmooth { a[i].type = .sharp; return }
    let isEnd = i == 0 || i == a.count - 1
    if a[i].type == .smooth && !isEnd {
      let other = side == .hin ? a[i].hout : a[i].hin
      let L = Geometry.orOne(h.length), Lo = other.length == 0 ? L : other.length
      let mirrored = Handle(dx: -h.dx / L * Lo, dy: -h.dy / L * Lo)
      if side == .hin { a[i].hout = mirrored } else { a[i].hin = mirrored }
    }
  }

  static func mode(of p: Anchor) -> PointMode {
    if p.hin.length < 1e-6 && p.hout.length < 1e-6 { return .straight }
    return p.type == .sharp ? .sharp : .smooth
  }

  public func pointMode(_ i: Int, line: Line = .wall) -> PointMode { PotLayer.mode(of: anchors(line)[i]) }

  public mutating func setPointMode(_ i: Int, _ mode: PointMode, line: Line = .wall) {
    let k = PotLayer.path(line)
    var a = self[keyPath: k]
    guard a.indices.contains(i) else { return }
    defer { self[keyPath: k] = a }
    let isEnd = i == 0 || i == a.count - 1
    if mode == .straight { a[i].type = .sharp; a[i].hin = .zero; a[i].hout = .zero; return }
    if PotLayer.mode(of: a[i]) == .straight { Geometry.autoHandle(&a, i) }
    a[i].type = isEnd ? .smooth : (mode == .sharp ? .sharp : .smooth)
    if mode == .smooth && !isEnd {
      // line the handles up along their average direction, keeping each one's length
      let p = a[i]
      let li = p.hin.length, lo = p.hout.length
      if li < 1e-6 || lo < 1e-6 { Geometry.autoHandle(&a, i); return }
      var dx = p.hout.dx / lo - p.hin.dx / li, dy = p.hout.dy / lo - p.hin.dy / li
      let L = Geometry.orOne(hypot(dx, dy)); dx /= L; dy /= L
      a[i].hout = Handle(dx: dx * lo, dy: dy * lo); a[i].hin = Handle(dx: -dx * li, dy: -dy * li)
    }
  }

  /// Split segment i at t without changing the curve's shape (de Casteljau). Returns the new point's index.
  @discardableResult
  public mutating func splitSegment(_ i: Int, _ t: Double, line: Line = .wall) -> Int {
    let k = PotLayer.path(line)
    var a = self[keyPath: k]
    let c = Geometry.segCtrl(a, i)
    func L(_ a: P, _ b: P) -> P { P(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }
    let p01 = L(c[0], c[1]), p12 = L(c[1], c[2]), p23 = L(c[2], c[3])
    let p012 = L(p01, p12), p123 = L(p12, p23), m = L(p012, p123)
    a[i].hout = Handle(dx: p01.x - a[i].x, dy: p01.y - a[i].y)
    a[i + 1].hin = Handle(dx: p23.x - a[i + 1].x, dy: p23.y - a[i + 1].y)
    a.insert(Anchor(
      x: max(line == .wall ? 0.3 : 0, m.x), y: m.y, type: .smooth,
      hin: Handle(dx: p012.x - m.x, dy: p012.y - m.y), hout: Handle(dx: p123.x - m.x, dy: p123.y - m.y)
    ), at: i + 1)
    self[keyPath: k] = a
    return i + 1
  }

  public var canAddPoint: Bool { pts.count - 2 < PotLayer.maxWallPoints }
  public func canAddPoint(_ line: Line) -> Bool { anchors(line).count < PotLayer.maxAnchors(line) }

  static func nearestOnCurve(_ a: [Anchor], _ x: Double, _ y: Double) -> (d: Double, i: Int, t: Double) {
    var best = (d: Double.infinity, i: 0, t: 0.0)
    for i in 0..<(a.count - 1) {
      let c = Geometry.segCtrl(a, i)
      for j in 1..<100 {
        let q = Geometry.bez(c, Double(j) / 100), d = hypot(q.x - x, q.y - y)
        if d < best.d { best = (d, i, Double(j) / 100) }
      }
    }
    return best
  }

  /// Add a point near (x, y): on the wall if within `tol`, otherwise at that height. Returns its index.
  public mutating func addPoint(atX x: Double, y: Double, tolerance tol: Double) -> Int? {
    guard canAddPoint else { return nil }
    let best = PotLayer.nearestOnCurve(pts, x, y)
    if best.d <= tol { return splitSegment(best.i, best.t) }

    // away from the wall: add it to the nearest stretch of wall, where you tapped
    if y < 0 { return nil }
    let i = splitSegment(best.i, best.t)
    pts[i].x = max(0, x); pts[i].y = y
    Geometry.autoHandle(&pts, i)
    return i
  }

  /// Add a point to the trim outline if (x, y) is within `tol` of it and nearer to it than to the wall.
  public mutating func addTrimPoint(atX x: Double, y: Double, tolerance tol: Double) -> Int? {
    guard hasTrimOutline, canAddPoint(.trim) else { return nil }
    let bt = PotLayer.nearestOnCurve(trimPts, x, y)
    guard bt.d <= tol, bt.d <= PotLayer.nearestOnCurve(pts, x, y).d else { return nil }
    return splitSegment(bt.i, bt.t, line: .trim)
  }

  @discardableResult
  public mutating func addPointInBiggestGap(line: Line = .wall) -> Int? {
    guard canAddPoint(line) else { return nil }
    let a = anchors(line)
    var best = 0, gap = -1.0
    for i in 0..<(a.count - 1) {
      let g = hypot(a[i + 1].x - a[i].x, a[i + 1].y - a[i].y)
      if g > gap { gap = g; best = i }
    }
    return splitSegment(best, 0.5, line: line)
  }

  public mutating func removePoint(_ i: Int, line: Line = .wall) {
    let k = PotLayer.path(line)
    if i <= 0 || i >= self[keyPath: k].count - 1 { return }
    self[keyPath: k].remove(at: i)
  }
}

// MARK: - Formatting, as on the website

public enum VolumeUnit: String, CaseIterable, Sendable { case ml, floz }
public enum WeightUnit: String, CaseIterable, Sendable { case g, lb }

public enum Format {
  public static let mlPerFlOz = 29.5735
  public static let gPerLb = 453.592

  /// Rounds like the website's fx(): half away from zero isn't guaranteed there either; this matches Math.round.
  public static func fx(_ v: Double, _ d: Int = 1) -> String {
    let p = pow(10.0, Double(d))
    let r = (v * p + 0.5).rounded(.down) / p
    return String(format: "%.\(d)f", r)
  }

  public static func volume(_ ml: Double, _ unit: VolumeUnit) -> String {
    unit == .ml ? "\(grouped(Int((ml + 0.5).rounded(.down)))) ml" : "\(fx(ml / mlPerFlOz, 1)) fl oz"
  }

  public static func weight(_ g: Double, _ unit: WeightUnit) -> String {
    unit == .g ? "\(grouped(Int((g + 0.5).rounded(.down)))) g" : "\(fx(g / gPerLb, 2)) lbs"
  }

  static func grouped(_ n: Int) -> String {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.maximumFractionDigits = 0
    return f.string(from: NSNumber(value: n)) ?? String(n)
  }
}
