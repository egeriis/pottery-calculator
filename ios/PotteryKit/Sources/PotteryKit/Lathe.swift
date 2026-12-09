import Foundation

/// The 3D view's geometry: a layer's cross-section turned about the centre line, as on the
/// website (web/src/view3d.js). Pure numbers; the app hands them to SceneKit.
public enum Lathe {
  /// The closed cross-section, from the centre of the base round the clay and back to the
  /// centre of the floor (x = radius, y = height, fired cm). A pot whose wall can't be
  /// offset is drawn solid.
  public static func sectionLoop(_ r: Results) -> [P] {
    let chain = r.ok ? r.clayChain : r.outer
    guard let last = chain.last else { return [] }
    let end = r.ok ? (r.inner.first?.y ?? last.y) : last.y
    var out: [P] = []
    for p in [P(x: 0, y: 0)] + chain + [P(x: 0, y: end)] {
      // drop repeated points, so every segment has a direction
      if let q = out.last, hypot(p.x - q.x, p.y - q.y) <= 1e-4 { continue }
      out.append(P(x: p.x, y: p.y))
    }
    return out
  }

  /// The clay a trim outline adds outside the wall, closed along the base line; empty without
  /// one. Same direction as sectionLoop: up the outside, down the inside.
  public static func trimSectionLoop(_ r: Results) -> [P] {
    guard r.trimLoop.count > 2, r.trimVol > 0 else { return [] }
    var out: [P] = []
    for p in r.trimLoop + [r.trimLoop[0]] {
      if let q = out.last, hypot(p.x - q.x, p.y - q.y) <= 1e-4 { continue }
      out.append(P(x: p.x, y: p.y))
    }
    return out
  }

  /// A loop turned upside down within height h (rim on the base line), run backwards so it
  /// still goes up the outside and its normals still point out. Matches flipLoop() on the website.
  public static func flipped(_ loop: [P], height h: Double) -> [P] {
    loop.reversed().map { P(x: $0.x, y: h - $0.y) }
  }

  public struct Mesh: Sendable {
    /// x, y, z per vertex; three vertices per triangle.
    public var positions: [Float] = []
    public var normals: [Float] = []
    public var vertexCount: Int { positions.count / 3 }
  }

  /// Corners sharper than 35° get a crisp edge; gentler bends are shaded smooth.
  static let crease = cos(35 * Double.pi / 180)

  /// The loop turned about the y axis from a0 to a1 (radians), a point at angle t landing at
  /// (x cos t, y, −x sin t). Each segment is its own band, so creases stay crisp. Triangles
  /// run counter-clockwise seen from the side their normal points to.
  public static func mesh(_ loop: [P], from a0: Double, to a1: Double, steps: Int) -> Mesh {
    var m = Mesh()
    guard loop.count > 1, steps > 0 else { return m }
    var seg: [(x: Double, y: Double)] = []
    for i in 0..<(loop.count - 1) {
      let dx = loop[i + 1].x - loop[i].x, dy = loop[i + 1].y - loop[i].y, L = max(hypot(dx, dy), 1e-12)
      seg.append((dy / L, -dx / L)) // outward when the loop runs up the outside
    }
    func blend(_ i: Int, _ j: Int) -> (x: Double, y: Double)? {
      guard i >= 0, j < seg.count else { return nil }
      let a = seg[i], b = seg[j]
      guard a.x * b.x + a.y * b.y >= crease else { return nil }
      let x = a.x + b.x, y = a.y + b.y, L = max(hypot(x, y), 1e-12)
      return (x / L, y / L)
    }
    m.positions.reserveCapacity(seg.count * steps * 18)
    m.normals.reserveCapacity(seg.count * steps * 18)
    for i in 0..<seg.count {
      let nA = blend(i - 1, i) ?? seg[i], nB = blend(i, i + 1) ?? seg[i]
      let A = loop[i], B = loop[i + 1]
      for k in 0..<steps {
        let t0 = a0 + (a1 - a0) * Double(k) / Double(steps), t1 = a0 + (a1 - a0) * Double(k + 1) / Double(steps)
        let c0 = cos(t0), s0 = sin(t0), c1 = cos(t1), s1 = sin(t1)
        let quad: [(P, (x: Double, y: Double), Double, Double)] = [
          (A, nA, c0, s0), (B, nB, c1, s1), (B, nB, c0, s0),
          (A, nA, c0, s0), (A, nA, c1, s1), (B, nB, c1, s1),
        ]
        for (p, n, c, s) in quad {
          m.positions += [Float(p.x * c), Float(p.y), Float(-p.x * s)]
          m.normals += [Float(n.x * c), Float(n.y), Float(-n.x * s)]
        }
      }
    }
    return m
  }
}
