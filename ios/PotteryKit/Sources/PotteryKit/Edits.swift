import Foundation

/// Shape edits, ported from web/src/editor.js. All values are fired cm.
public enum PointMode: String, CaseIterable, Sendable { case smooth, sharp, straight }
public enum InsideSize: Sendable { case rim, max, floor, depth }

extension Design {
  public var height: Double { pts[pts.count - 1].y }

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

  public mutating func setRimDiameter(_ d: Double) { pts[pts.count - 1].x = d / 2 }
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
      case .rim: pts[pts.count - 1].x = max(0.3, pts[pts.count - 1].x + d / 2)
      case .floor: pts[0].x = max(0.3, pts[0].x + d / 2)
      case .max: setMaxRadius(r.maxR + d / 2)
      case .depth: setHeight(max(floor + 0.2, r.H + d))
      }
    }
  }

  public mutating func movePoint(_ i: Int, x: Double, y: Double) {
    let n = pts.count
    pts[i].x = max(0.3, x)
    if i == 0 { pts[i].y = 0 }
    else if i == n - 1 { pts[i].y = max(pts[n - 2].y + 0.2, y) }
    else {
      let lo = pts[i - 1].y + 0.1, hi = pts[i + 1].y - 0.1
      pts[i].y = lo < hi ? min(max(y, lo), hi) : (pts[i - 1].y + pts[i + 1].y) / 2
    }
  }

  public enum Side: Sendable { case hin, hout }

  public mutating func moveHandle(_ i: Int, _ side: Side, x: Double, y: Double, breakSmooth: Bool = false) {
    let h = Handle(dx: x - pts[i].x, dy: y - pts[i].y)
    if side == .hin { pts[i].hin = h } else { pts[i].hout = h }
    if breakSmooth { pts[i].type = .sharp; return }
    let isEnd = i == 0 || i == pts.count - 1
    if pts[i].type == .smooth && !isEnd {
      let other = side == .hin ? pts[i].hout : pts[i].hin
      let L = Geometry.orOne(h.length), Lo = other.length == 0 ? L : other.length
      let mirrored = Handle(dx: -h.dx / L * Lo, dy: -h.dy / L * Lo)
      if side == .hin { pts[i].hout = mirrored } else { pts[i].hin = mirrored }
    }
  }

  public func pointMode(_ i: Int) -> PointMode {
    let p = pts[i]
    if p.hin.length < 1e-6 && p.hout.length < 1e-6 { return .straight }
    return p.type == .sharp ? .sharp : .smooth
  }

  public mutating func setPointMode(_ i: Int, _ mode: PointMode) {
    guard pts.indices.contains(i) else { return }
    let isEnd = i == 0 || i == pts.count - 1
    if mode == .straight { pts[i].type = .sharp; pts[i].hin = .zero; pts[i].hout = .zero; return }
    if pointMode(i) == .straight { Geometry.autoHandle(&pts, i) }
    pts[i].type = isEnd ? .smooth : (mode == .sharp ? .sharp : .smooth)
    if mode == .smooth && !isEnd {
      // line the handles up along their average direction, keeping each one's length
      let p = pts[i]
      let li = p.hin.length, lo = p.hout.length
      if li < 1e-6 || lo < 1e-6 { Geometry.autoHandle(&pts, i); return }
      var dx = p.hout.dx / lo - p.hin.dx / li, dy = p.hout.dy / lo - p.hin.dy / li
      let L = Geometry.orOne(hypot(dx, dy)); dx /= L; dy /= L
      pts[i].hout = Handle(dx: dx * lo, dy: dy * lo); pts[i].hin = Handle(dx: -dx * li, dy: -dy * li)
    }
  }

  /// Split segment i at t without changing the curve's shape (de Casteljau). Returns the new point's index.
  @discardableResult
  public mutating func splitSegment(_ i: Int, _ t: Double) -> Int {
    let c = Geometry.segCtrl(pts, i)
    func L(_ a: P, _ b: P) -> P { P(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }
    let p01 = L(c[0], c[1]), p12 = L(c[1], c[2]), p23 = L(c[2], c[3])
    let p012 = L(p01, p12), p123 = L(p12, p23), m = L(p012, p123)
    pts[i].hout = Handle(dx: p01.x - pts[i].x, dy: p01.y - pts[i].y)
    pts[i + 1].hin = Handle(dx: p23.x - pts[i + 1].x, dy: p23.y - pts[i + 1].y)
    pts.insert(Anchor(
      x: max(0.3, m.x), y: m.y, type: .smooth,
      hin: Handle(dx: p012.x - m.x, dy: p012.y - m.y), hout: Handle(dx: p123.x - m.x, dy: p123.y - m.y)
    ), at: i + 1)
    return i + 1
  }

  public var canAddPoint: Bool { pts.count - 2 < Design.maxWallPoints }

  /// Add a point near (x, y): on the wall if within `tol`, otherwise at that height. Returns its index.
  public mutating func addPoint(atX x: Double, y: Double, tolerance tol: Double) -> Int? {
    guard canAddPoint else { return nil }
    var best = (d: Double.infinity, i: 0, t: 0.0)
    for i in 0..<(pts.count - 1) {
      let c = Geometry.segCtrl(pts, i)
      for j in 1..<100 {
        let q = Geometry.bez(c, Double(j) / 100), d = hypot(q.x - x, q.y - y)
        if d < best.d { best = (d, i, Double(j) / 100) }
      }
    }
    if best.d <= tol { return splitSegment(best.i, best.t) }

    // away from the wall: insert by height and give the new point its own smooth handles
    let H = height
    if y <= 0.1 || y >= H - 0.1 { return nil }
    guard let i = pts.firstIndex(where: { $0.y > y }), i > 0 else { return nil }
    if pts[i - 1].y > y - 0.1 || pts[i].y < y + 0.1 { return nil }
    pts.insert(Anchor(x: max(0.3, x), y: y, type: .smooth), at: i)
    Geometry.autoHandle(&pts, i)
    return i
  }

  @discardableResult
  public mutating func addPointInBiggestGap() -> Int? {
    guard canAddPoint else { return nil }
    var best = 0, gap = -1.0
    for i in 0..<(pts.count - 1) {
      let g = pts[i + 1].y - pts[i].y
      if g > gap { gap = g; best = i }
    }
    return splitSegment(best, 0.5)
  }

  public mutating func removePoint(_ i: Int) {
    if i <= 0 || i >= pts.count - 1 { return }
    pts.remove(at: i)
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
