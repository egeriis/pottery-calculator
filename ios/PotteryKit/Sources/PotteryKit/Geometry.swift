import Foundation

/// A point on a sampled profile. `corner` marks a sharp anchor.
public struct P: Equatable, Sendable {
  public var x: Double
  public var y: Double
  public var corner = false
  public init(x: Double, y: Double, corner: Bool = false) { self.x = x; self.y = y; self.corner = corner }
}

public struct Results: Sendable {
  public var outer: [P] = []
  public var H = 0.0
  public var maxR = 0.0, maxY = 0.0
  public var ok = false
  public var inner: [P] = []
  public var brim = 0.0, depth = 0.0, fillLevel = 0.0
  public var cavBrim: [P] = [], cavFill: [P] = []
  public var brimVol = 0.0, fillVol = 0.0
  public var clayChain: [P] = []
  public var clay = 0.0
  public var inRimR = 0.0, inFloorR = 0.0, inMaxR = 0.0, inMaxY = 0.0
  public var closed = false
  public var fillLineR = 0.0
  public var warnings: [String] = []
  /// The trimmed-away region as a closed loop (empty without a trim outline), and its fired volume.
  public var trimLoop: [P] = []
  public var trimVol = 0.0
}

/// A line-for-line port of web/src/geometry.js. Keep the two in step: the tests compare this
/// with shared/fixtures/geometry.json, which the website generates.
public enum Geometry {
  // Handles for a smooth curve, pointing along the line between the neighbours.
  public static func autoHandle(_ pts: inout [Anchor], _ i: Int) {
    let p = pts[i]
    if i == 0 {
      let b = pts[i + 1]
      pts[i].hin = .zero
      pts[i].hout = Handle(dx: (b.x - p.x) / 3, dy: (b.y - p.y) / 3)
      return
    }
    if i == pts.count - 1 {
      let a = pts[i - 1]
      pts[i].hout = .zero
      pts[i].hin = Handle(dx: (a.x - p.x) / 3, dy: (a.y - p.y) / 3)
      return
    }
    let a = pts[i - 1], b = pts[i + 1]
    var tx = b.x - a.x, ty = b.y - a.y
    let L = orOne(hypot(tx, ty)); tx /= L; ty /= L
    let lo = hypot(b.x - p.x, b.y - p.y) / 3, li = hypot(p.x - a.x, p.y - a.y) / 3
    pts[i].hout = Handle(dx: tx * lo, dy: ty * lo)
    pts[i].hin = Handle(dx: -tx * li, dy: -ty * li)
  }

  public static func withAutoHandles(_ xy: [(Double, Double)]) -> [Anchor] {
    var pts = xy.map { Anchor(x: $0.0, y: $0.1, type: .smooth) }
    for i in pts.indices { autoHandle(&pts, i) }
    return pts
  }

  public static func segCtrl(_ pts: [Anchor], _ i: Int) -> [P] {
    let a = pts[i], b = pts[i + 1]
    return [P(x: a.x, y: a.y), P(x: a.x + a.hout.dx, y: a.y + a.hout.dy), P(x: b.x + b.hin.dx, y: b.y + b.hin.dy), P(x: b.x, y: b.y)]
  }

  public static func bez(_ c: [P], _ t: Double) -> P {
    let u = 1 - t, A = u * u * u, B = 3 * u * u * t, C = 3 * u * t * t, D = t * t * t
    return P(x: A * c[0].x + B * c[1].x + C * c[2].x + D * c[3].x, y: A * c[0].y + B * c[1].y + C * c[2].y + D * c[3].y)
  }

  public static func sampleOuter(_ pts: [Anchor], per: Int = 48) -> [P] {
    var out: [P] = []
    for i in 0..<(pts.count - 1) {
      let c = segCtrl(pts, i)
      for j in 0..<per {
        var q = bez(c, Double(j) / Double(per)); q.x = max(0, q.x)
        if j == 0 && i > 0 && pts[i].type == .sharp { q.corner = true }
        out.append(q)
      }
    }
    let last = pts[pts.count - 1]
    out.append(P(x: last.x, y: last.y))
    return out
  }

  static func segIntersect(_ a: P, _ b: P, _ c: P, _ d: P) -> P? {
    let rx = b.x - a.x, ry = b.y - a.y, sx = d.x - c.x, sy = d.y - c.y
    let den = rx * sy - ry * sx
    if abs(den) < 1e-12 { return nil }
    let t = ((c.x - a.x) * sy - (c.y - a.y) * sx) / den
    let u = ((c.x - a.x) * ry - (c.y - a.y) * rx) / den
    return t > 0 && t < 1 && u > 0 && u < 1 ? P(x: a.x + rx * t, y: a.y + ry * t) : nil
  }

  // Cut out the little loops an offset curve makes where the wall bends tighter than its thickness.
  static func removeLoops(_ p: [P], _ W: Int = 90) -> [P] {
    var out: [P] = []
    var i = 0
    while i < p.count {
      out.append(p[i])
      if i + 1 >= p.count { break }
      var cut = -1
      var hit: P? = nil
      var j = min(p.count - 2, i + W)
      while j >= i + 2 {
        if let x = segIntersect(p[i], p[i + 1], p[j], p[j + 1]) { cut = j; hit = x; break }
        j -= 1
      }
      if cut >= 0, let hit { out.append(hit); i = cut + 1 } else { i += 1 }
    }
    return out
  }

  // JavaScript's `x || 1` for lengths: zero becomes one.
  @inline(__always) static func orOne(_ v: Double) -> Double { v == 0 || v.isNaN ? 1 : v }

  // Offset the outer wall inward by the wall thickness, measured perpendicular to the wall.
  // Sharp corners get a mitred inner corner so the wall keeps its full thickness there.
  static func offsetInward(_ poly: [P], _ t: Double) -> [P] {
    let n = poly.count
    var raw: [P] = []
    func unit(_ a: P, _ b: P) -> (x: Double, y: Double) {
      let x = b.x - a.x, y = b.y - a.y, L = orOne(hypot(x, y))
      return (x / L, y / L)
    }
    for i in 0..<n {
      let p = poly[i]
      var q: P
      if p.corner && i > 0 && i < n - 1 {
        let t1 = unit(poly[i - 1], p), t2 = unit(p, poly[i + 1])
        let n1 = (x: -t1.y, y: t1.x), n2 = (x: -t2.y, y: t2.x)
        let mx = n1.x + n2.x, my = n1.y + n2.y
        let d = 1 + n1.x * n2.x + n1.y * n2.y
        var f = d > 1e-3 ? t / d : 0
        if hypot(mx, my) * f > 4 * t { f = 4 * t / orOne(hypot(mx, my)) } // cap needle-sharp spikes
        q = P(x: p.x + mx * f, y: p.y + my * f)
      } else {
        let tg = unit(poly[max(i - 1, 0)], poly[min(i + 1, n - 1)])
        q = P(x: p.x - tg.y * t, y: p.y + tg.x * t)
      }
      q.x = max(0, q.x)
      raw.append(q)
    }
    return removeLoops(raw)
  }

  // Inner wall from the top of the floor up to the inside of the rim.
  static func innerProfile(_ outer: [P], _ wall: Double, _ floor: Double) -> [P] {
    let inn = offsetInward(outer, wall)
    guard let i = inn.firstIndex(where: { $0.y >= floor }) else { return [] }
    let start: P
    if i == 0 {
      let a = inn[0], b = inn.count > 1 ? inn[1] : inn[0]
      let dx = b.x - a.x, dy = b.y - a.y
      start = dy > 1e-6 ? P(x: max(0, a.x - dx * (a.y - floor) / dy), y: floor) : P(x: a.x, y: floor)
    } else {
      let a = inn[i - 1], b = inn[i], w = (floor - a.y) / (b.y - a.y)
      start = P(x: a.x + (b.x - a.x) * w, y: floor)
    }
    let rest = inn[i...].filter { !($0.x == start.x && $0.y == start.y) }
    return [start] + rest.map { P(x: $0.x, y: $0.y) }
  }

  /// The part of a closed loop at or below a liquid level (Sutherland–Hodgman against one line).
  /// Works for any simple loop: pieces joined along the level line add no volume.
  public static func clipBelow(_ loop: [P], _ level: Double) -> [P] {
    var out: [P] = []
    for i in 0..<loop.count {
      let a = loop[i], b = loop[(i + 1) % loop.count]
      let ain = a.y <= level, bin = b.y <= level
      if ain { out.append(a) }
      if ain != bin {
        let w = (level - a.y) / (b.y - a.y)
        out.append(P(x: a.x + (b.x - a.x) * w, y: level))
      }
    }
    return out
  }

  // Volume of revolution about the vertical axis for a closed profile loop: ∮ πx² dy.
  // Signed: positive when the loop runs up its outer side and down its inner side.
  public static func signedLoopVolume(_ loop: [P]) -> Double {
    var v = 0.0
    for i in 0..<loop.count {
      let a = loop[i], b = loop[(i + 1) % loop.count]
      v += (b.y - a.y) * (a.x * a.x + a.x * b.x + b.x * b.x)
    }
    return v * Double.pi / 3
  }
  public static func loopVolume(_ loop: [P]) -> Double { abs(signedLoopVolume(loop)) }

  /// Heights where two edges of a closed loop properly cross (not where neighbours meet).
  /// A profile that folds back on itself, like a rim turned in for a lid gallery, gives a clay
  /// section whose wall bands overlap. Matches loopCrossings() on the website.
  public static func loopCrossings(_ loop: [P]) -> [Double] {
    let n = loop.count
    struct Seg { var i: Int; var a: P; var b: P; var y0: Double; var y1: Double }
    var segs: [Seg] = []
    for i in 0..<n {
      let a = loop[i], b = loop[(i + 1) % n]
      segs.append(Seg(i: i, a: a, b: b, y0: min(a.y, b.y), y1: max(a.y, b.y)))
    }
    segs.sort { $0.y0 != $1.y0 ? $0.y0 < $1.y0 : $0.i < $1.i }
    var ys: [Double] = []
    for j in 0..<n {
      let s1 = segs[j]
      var k = j + 1
      while k < n && segs[k].y0 <= s1.y1 {
        let s2 = segs[k]
        k += 1
        let d = abs(s1.i - s2.i)
        if d == 1 || d == n - 1 { continue }
        let rx = s1.b.x - s1.a.x, ry = s1.b.y - s1.a.y, sx = s2.b.x - s2.a.x, sy = s2.b.y - s2.a.y
        let den = rx * sy - ry * sx
        if abs(den) < 1e-12 { continue }
        let qx = s2.a.x - s1.a.x, qy = s2.a.y - s1.a.y
        let t = (qx * sy - qy * sx) / den, u = (qx * ry - qy * rx) / den
        if t > 1e-9 && t < 1 - 1e-9 && u > 1e-9 && u < 1 - 1e-9 { ys.append(s1.a.y + t * ry) }
      }
    }
    return ys
  }

  /// Volume of revolution of the region a closed loop encloses, counting overlaps once
  /// (nonzero winding). Same as loopVolume for a loop that doesn't cross itself; for one that
  /// does, worked out exactly slab by slab. Matches regionVolume() on the website.
  public static func regionVolume(_ loop: [P]) -> Double {
    let crossings = loopCrossings(loop)
    if crossings.isEmpty { return loopVolume(loop) }
    let n = loop.count
    let ys = (loop.map { $0.y } + crossings).sorted()
    func xAt(_ a: P, _ b: P, _ y: Double) -> Double { a.x + (b.x - a.x) * (y - a.y) / (b.y - a.y) }
    struct Hit { var i: Int; var xm, x0, x1: Double; var w: Int }
    var v = 0.0
    for k in 0..<(ys.count - 1) {
      let y0 = ys[k], y1 = ys[k + 1]
      if y1 - y0 < 1e-12 { continue }
      let ym = (y0 + y1) / 2
      var hits: [Hit] = []
      for i in 0..<n {
        let a = loop[i], b = loop[(i + 1) % n]
        if (a.y <= ym) == (b.y <= ym) { continue }
        hits.append(Hit(i: i, xm: xAt(a, b, ym), x0: xAt(a, b, y0), x1: xAt(a, b, y1), w: b.y > a.y ? 1 : -1))
      }
      hits.sort { $0.xm != $1.xm ? $0.xm < $1.xm : $0.i < $1.i }
      var wind = 0
      for h in 0..<max(0, hits.count - 1) {
        wind += hits[h].w
        if wind == 0 { continue }
        let L = hits[h], R = hits[h + 1]
        // x is linear across the slab, so Simpson's rule is exact for x²
        func f(_ xl: Double, _ xr: Double) -> Double { xr * xr - xl * xl }
        v += (y1 - y0) / 6 * (f(L.x0, R.x0) + 4 * f(L.xm, R.xm) + f(L.x1, R.x1))
      }
    }
    return abs(v) * Double.pi
  }

  // MARK: Trim outline
  // An optional second outline around the lower pot: the clay as thrown, before trimming.
  // The clay between it and the finished wall is what gets trimmed away.

  /// The point on a sampled profile nearest to p, lying on the stretch from sample i to i + 1.
  public static func nearestOnProfile(_ outer: [P], _ p: P) -> (x: Double, y: Double, i: Int, d: Double) {
    var best = (x: outer[0].x, y: outer[0].y, i: 0, d: Double.infinity)
    for i in 0..<(outer.count - 1) {
      let a = outer[i], b = outer[i + 1], dx = b.x - a.x, dy = b.y - a.y, L2 = dx * dx + dy * dy
      let t = L2 > 0 ? max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / L2)) : 0
      let x = a.x + dx * t, y = a.y + dy * t, d = hypot(p.x - x, p.y - y)
      if d < best.d { best = (x, y, i, d) }
    }
    return best
  }

  /// Up the trim outline, onto the wall where it ends, down the wall to the base corner,
  /// and back along the base line.
  public static func trimLoop(_ s: PotLayer, _ outer: [P]) -> [P] {
    guard s.hasTrimOutline else { return [] }
    let t = sampleOuter(s.trimPts, per: 24)
    let j = nearestOnProfile(outer, t[t.count - 1])
    return t + [P(x: j.x, y: j.y)] + outer[0...j.i].reversed().map { P(x: $0.x, y: $0.y, corner: $0.corner) }
  }

  /// A starting trim outline: a wider, thicker foot that rises to meet the wall a third of the way up.
  public static func defaultTrimOutline(_ s: PotLayer) -> [Anchor] {
    let outer = sampleOuter(s.pts)
    var H = 0.0
    for p in outer { H = max(H, p.y) }
    let join = outer.first(where: { $0.y >= H * 0.3 }) ?? outer[outer.count - 1]
    let base = s.pts[0]
    let sx = max(base.x + 0.8, base.x + (join.x - base.x) * 0.6)
    return withAutoHandles([(sx, 0), (max(sx, join.x) + 0.3, join.y * 0.5), (join.x, join.y)])
  }

  static func addTrim(_ s: PotLayer, _ res: inout Results) {
    res.trimLoop = trimLoop(s, res.outer)
    res.trimVol = res.trimLoop.isEmpty ? 0 : max(0, signedLoopVolume(res.trimLoop))
  }

  // The profile can go anywhere: the rim may sit below the shoulder or reach the axis to close
  // the form. Capacity is the cavity below the rim's inner edge (or all of it, when closed).
  public static func compute(_ s: PotLayer) -> Results {
    var res = Results()
    let outer = sampleOuter(s.pts)
    var H = 0.0
    for p in outer { H = max(H, p.y) }
    res.outer = outer; res.H = H
    var mr = (r: 0.0, y: 0.0)
    for p in outer where p.x > mr.r { mr = (p.x, p.y) }
    res.maxR = mr.r; res.maxY = mr.y

    let inner = s.floor < H ? innerProfile(outer, s.wall, s.floor) : []
    res.inner = inner
    if inner.count < 2 {
      res.warnings.append("The floor is thicker than the pot is tall.")
      res.ok = false
      res.clay = loopVolume([P(x: 0, y: 0)] + outer + [P(x: 0, y: outer[outer.count - 1].y)])
      addTrim(s, &res)
      return res
    }
    res.ok = true
    let end = inner[inner.count - 1]
    res.closed = end.x <= 1e-3
    var top = -Double.infinity
    for p in inner { top = max(top, p.y) }
    let rimY = outer[outer.count - 1].y
    res.brim = res.closed ? top : min(rimY, end.y)
    res.depth = res.brim - s.floor
    res.fillLevel = max(s.floor, res.brim - s.fill)
    let cavity = [P(x: 0, y: s.floor)] + inner + [P(x: 0, y: end.y)]
    res.cavBrim = clipBelow(cavity, res.brim)
    res.cavFill = clipBelow(cavity, res.fillLevel)
    res.brimVol = regionVolume(res.cavBrim)
    res.fillVol = res.fillLevel > s.floor ? regionVolume(res.cavFill) : 0
    for p in res.cavFill where abs(p.y - res.fillLevel) < 1e-9 { res.fillLineR = max(res.fillLineR, p.x) }
    res.clayChain = outer + inner.reversed()
    res.clay = regionVolume([P(x: 0, y: 0)] + res.clayChain + [P(x: 0, y: s.floor)])
    addTrim(s, &res)

    res.inRimR = end.x
    res.inFloorR = inner[0].x
    var im = (r: 0.0, y: 0.0)
    for p in res.cavBrim where p.x > im.r { im = (p.x, p.y) }
    res.inMaxR = im.r; res.inMaxY = im.y

    // Touching the axis is fine where the form closes at the rim, not anywhere else.
    var lastOff = inner.count - 1
    while lastOff >= 0 && inner[lastOff].x <= 1e-3 { lastOff -= 1 }
    if inner.prefix(max(lastOff, 0)).contains(where: { $0.x <= 1e-3 }) {
      res.warnings.append("The walls meet in the middle: the wall is too thick for this form.")
    }
    return res
  }

  /// 1 / (1 − shrinkage): multiply fired sizes by this to get thrown sizes.
  public static func shrinkFactor(_ s: PotLayer) -> Double { 1 / (1 - min(s.shrink, 60) / 100) }

  public static func maxHeight(_ pts: [Anchor]) -> Double {
    var m = 0.0
    for p in sampleOuter(pts, per: 24) { m = max(m, p.y) }
    return m
  }

  public static func maxRadius(_ pts: [Anchor]) -> Double {
    var m = 0.0
    for p in sampleOuter(pts, per: 24) { m = max(m, p.x) }
    return m
  }

  /// Raw clay in grams: in the pot, trimmed away, and the total; and the wet clay volume in cm³.
  /// With a trim outline the trimmings are the clay it encloses and the percentage is ignored;
  /// without one, the trimming allowance percentage is added instead.
  public static func rawClay(_ s: PotLayer, _ r: Results) -> (inPot: Double, trimmed: Double, total: Double, fromOutline: Bool, wetVolume: Double) {
    let k3 = pow(shrinkFactor(s), 3)
    let wet = r.clay * k3 * s.density
    let fromOutline = s.hasTrimOutline
    let trimmed = fromOutline ? r.trimVol * k3 * s.density : wet * s.trim / 100
    return (wet, trimmed, wet + trimmed, fromOutline, r.clay * k3)
  }
}

extension Design {
  /// Every layer's results and raw clay (g), and the capacity (ml) and clay they add up to.
  /// Matches designTotals() on the website.
  public func totals() -> (layers: [(r: Results, clay: Double)], capacity: Double, clay: Double) {
    let each = layers.map { l -> (r: Results, clay: Double) in
      let r = Geometry.compute(l)
      return (r, Geometry.rawClay(l, r).total)
    }
    // upside-down layers (lids and the like) hold nothing as they sit, so they don't add capacity
    var capacity = 0.0
    for (i, x) in each.enumerated() where !layers[i].upsideDown { capacity += x.r.brimVol }
    return (each, capacity, each.reduce(0) { $0 + $1.clay })
  }
}
