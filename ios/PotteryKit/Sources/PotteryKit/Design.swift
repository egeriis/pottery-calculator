import Foundation

// A pot design, in the same format as the website and .pot.json files.
// All lengths are fired cm (wall and floor too), shrink and trim are percent, density g/cm³.
// The profile runs from the base corner (first) up the outer wall to the rim (last);
// x is radius, y is height, and each anchor has bezier handles as offsets.

public struct Handle: Codable, Equatable, Hashable, Sendable {
  public var dx: Double
  public var dy: Double
  public init(dx: Double, dy: Double) { self.dx = dx; self.dy = dy }
  public static let zero = Handle(dx: 0, dy: 0)
  public var length: Double { hypot(dx, dy) }
}

public enum PointType: String, Codable, Sendable { case smooth, sharp }

public struct Anchor: Codable, Equatable, Hashable, Sendable {
  public var x: Double
  public var y: Double
  public var type: PointType
  public var hin: Handle
  public var hout: Handle
  public init(x: Double, y: Double, type: PointType = .smooth, hin: Handle = .zero, hout: Handle = .zero) {
    self.x = x; self.y = y; self.type = type; self.hin = hin; self.hout = hout
  }
}

/// One pot: a layer of a design. Each layer has its own profile, walls, clay and trim outline,
/// and its own calculations. `name` is the layer's own name ("" for none, shown as "Layer 1"
/// and so on); hidden layers aren't drawn unless selected.
public struct PotLayer: Equatable, Hashable, Sendable {
  public var name: String
  public var hidden: Bool
  /// Thrown upside down: drawn turned over within its own height, rim on the base line, in the
  /// drawing and the 3D view. The pot's own sizes, capacity and clay don't change.
  public var upsideDown: Bool = false
  /// How far the layer stands above (or, negative, below) the base line (fired cm), so a lid
  /// can sit on its pot.
  /// Only the drawing and the 3D view move; the pot's own numbers don't change.
  public var lift: Double = 0

  /// Sets the lift, rounded to 0.05 mm like the website.
  public mutating func setLift(_ v: Double) { lift = v.isFinite ? (v * 200).rounded() / 200 : 0 }
  public var shrink: Double
  public var wall: Double
  public var floor: Double
  public var fill: Double
  public var density: Double
  public var trim: Double
  public var pts: [Anchor]
  /// The optional trim outline: the clay as thrown, before trimming. Empty when there is none.
  /// It starts on the base line outside the base corner and ends on the outer wall.
  public var trimPts: [Anchor]
  /// A drawn trim outline that's switched off: kept, so switching it on again brings it back.
  public var trimOff: Bool

  public init(name: String = "", hidden: Bool = false, shrink: Double, wall: Double, floor: Double, fill: Double, density: Double, trim: Double, pts: [Anchor], trimPts: [Anchor] = [], trimOff: Bool = false) {
    self.name = name; self.hidden = hidden
    self.shrink = shrink; self.wall = wall; self.floor = floor
    self.fill = fill; self.density = density; self.trim = trim; self.pts = pts; self.trimPts = trimPts
    self.trimOff = trimOff
  }

  public static let maxWallPoints = 5
  public static let maxTrimPoints = 5

  /// True when there is a trim outline and it's switched on.
  public var hasTrimOutline: Bool { trimPts.count >= 2 && !trimOff }
  /// True when an outline has been drawn, on or off.
  public var hasDrawnTrimOutline: Bool { trimPts.count >= 2 }

  /// The name as shown: its own, or "Layer 2" and so on. Matches layerName() on the website.
  public func displayName(_ index: Int) -> String {
    let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
    return t.isEmpty ? "Layer \(index + 1)" : t
  }

  public static let `default` = PotLayer(
    shrink: 12, wall: 0.55, floor: 0.7, fill: 1.0, density: 1.9, trim: 10,
    pts: Geometry.withAutoHandles([(3.8, 0), (4.4, 3), (4.3, 7), (4.0, 10)])
  )

  /// A new layer to go with this one: the same clay and walls, three quarters the size.
  /// Matches newLayer() on the website.
  public func newLayer() -> PotLayer {
    var l = self
    let f = 0.75
    for i in l.pts.indices {
      l.pts[i].x *= f; l.pts[i].y *= f
      l.pts[i].hin.dx *= f; l.pts[i].hin.dy *= f; l.pts[i].hout.dx *= f; l.pts[i].hout.dy *= f
    }
    l.pts[0].x = max(0.3, l.pts[0].x)
    l.name = ""; l.hidden = false; l.upsideDown = false; l.lift = 0; l.trimPts = []; l.trimOff = false
    return l
  }
}

/// A design: one or more layers, each a pot drawn in the same view. Designs from before
/// layers existed are a single layer.
public struct Design: Equatable, Hashable, Sendable {
  public var name: String
  public var layers: [PotLayer]

  public init(name: String, layers: [PotLayer]) {
    self.name = name
    self.layers = layers.isEmpty ? [.default] : layers
  }

  public static let defaultName = "Untitled pot"
  public static let maxLayers = 8
  public static let `default` = Design(name: defaultName, layers: [.default])

  /// True when the file needs the layers list: more than one layer, or a single layer that has
  /// been named or hidden. Otherwise it's saved exactly as before layers.
  public var needsLayers: Bool { layers.count > 1 || !layers[0].name.isEmpty || layers[0].hidden || layers[0].upsideDown || layers[0].lift != 0 }
}

// MARK: - Reading designs leniently (same rules as sanitize() in web/src/geometry.js)

extension PotLayer {
  /// Builds a clean layer from a decoded JSON object (from JSONSerialization), or nil if it
  /// doesn't look like a pot. Matches the website's sanitizeLayer().
  public static func sanitize(_ any: Any?) -> PotLayer? {
    guard let o = any as? [String: Any], let rawPts = o["pts"] as? [Any], rawPts.count >= 2 else { return nil }
    func num(_ v: Any?) -> Double? {
      switch v {
      case let d as Double: return d.isFinite ? d : nil
      case let i as Int: return Double(i)
      case let b as Bool: return b ? 1 : 0
      case let n as NSNumber: return n.doubleValue.isFinite ? n.doubleValue : nil
      case let s as String:
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return 0 }
        return Double(t).flatMap { $0.isFinite ? $0 : nil }
      case is NSNull: return 0
      default: return nil
      }
    }
    func flag(_ v: Any?) -> Bool { (v as? Bool) ?? ((num(v) ?? 0) == 1) }
    func handle(_ v: Any?) -> Handle? {
      guard let h = v as? [String: Any], let dx = num(h["dx"]), let dy = num(h["dy"]) else { return nil }
      return Handle(dx: dx, dy: dy)
    }
    // anchors from a file; handles added to files from before handles existed
    func anchors(_ raw: [Any], max: Int) -> [Anchor]? {
      let dicts = raw.map { $0 as? [String: Any] ?? [:] }
      let hadHandles = dicts.allSatisfy { handle($0["hin"]) != nil && handle($0["hout"]) != nil }
      var pts: [Anchor] = []
      for p in dicts.prefix(max) {
        guard let x = num(p["x"]), let y = num(p["y"]) else { return nil }
        pts.append(Anchor(
          x: x, y: y, type: (p["type"] as? String) == "sharp" ? .sharp : .smooth,
          hin: handle(p["hin"]) ?? .zero, hout: handle(p["hout"]) ?? .zero
        ))
      }
      if !hadHandles { pts = Geometry.withAutoHandles(pts.map { ($0.x, $0.y) }) }
      pts[0].y = 0
      return pts
    }
    guard let pts = anchors(rawPts, max: maxWallPoints + 2) else { return nil }
    var trimPts: [Anchor] = []
    if let rawTrim = o["trimPts"] as? [Any], rawTrim.count >= 2 { trimPts = anchors(rawTrim, max: maxTrimPoints) ?? [] }
    let d = PotLayer.default
    var l = PotLayer(
      name: o["name"] as? String ?? "", hidden: flag(o["hidden"]),
      shrink: num(o["shrink"]) ?? d.shrink, wall: num(o["wall"]) ?? d.wall, floor: num(o["floor"]) ?? d.floor,
      fill: num(o["fill"]) ?? d.fill, density: num(o["density"]) ?? d.density, trim: num(o["trim"]) ?? d.trim,
      pts: pts, trimPts: trimPts, trimOff: !trimPts.isEmpty && flag(o["trimOff"])
    )
    l.upsideDown = flag(o["upsideDown"])
    if let lift = num(o["lift"]), lift.isFinite { l.lift = lift }
    return l
  }
}

extension Design {
  /// Builds a clean design from a decoded JSON object, or nil if it doesn't look like a pot
  /// design. Version 3 files have a `layers` list; older files are one pot at the top level.
  /// Matches the website's sanitize().
  public static func sanitize(_ any: Any?) -> Design? {
    guard let o = any as? [String: Any] else { return nil }
    var layers: [PotLayer] = []
    if let raw = o["layers"] as? [Any] { layers = raw.prefix(maxLayers).compactMap { PotLayer.sanitize($0) } }
    if layers.isEmpty {
      guard var only = PotLayer.sanitize(o) else { return nil }
      only.name = ""; only.hidden = false; only.upsideDown = false; only.lift = 0
      layers = [only]
    }
    let name = (o["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? defaultName
    return Design(name: name, layers: layers)
  }

  public static func fromJSON(_ data: Data) -> Design? {
    sanitize(try? JSONSerialization.jsonObject(with: data))
  }
}

// MARK: - Writing designs

/// One layer as stored in a version 3 file's `layers` list.
public struct LayerData: Codable, Equatable, Hashable, Sendable {
  /// Left out when the layer has no name of its own.
  public var name: String?
  /// true when hidden; left out otherwise.
  public var hidden: Bool?
  /// true when the layer is upside down; left out otherwise.
  public var upsideDown: Bool?
  /// fired cm above the base line; left out at 0.
  public var lift: Double?
  public var shrink, wall, floor, fill, density, trim: Double
  public var pts: [Anchor]
  public var trimPts: [Anchor]?
  public var trimOff: Bool?

  public init(_ l: PotLayer) {
    name = l.name.isEmpty ? nil : l.name
    hidden = l.hidden ? true : nil
    upsideDown = l.upsideDown ? true : nil
    lift = l.lift != 0 ? l.lift : nil
    shrink = l.shrink; wall = l.wall; floor = l.floor; fill = l.fill
    density = l.density; trim = l.trim; pts = l.pts
    trimPts = l.hasDrawnTrimOutline ? l.trimPts : nil
    trimOff = l.hasDrawnTrimOutline && l.trimOff ? true : nil
  }

  public var layer: PotLayer {
    var l = PotLayer(name: name ?? "", hidden: hidden ?? false, shrink: shrink, wall: wall, floor: floor, fill: fill,
                     density: density, trim: trim, pts: pts, trimPts: trimPts ?? [], trimOff: trimOff ?? false)
    l.upsideDown = upsideDown ?? false
    l.lift = lift ?? 0
    return l
  }
}

/// The design without its name: what the database keeps in designs.data. The first layer is
/// always at the top level, as in version 2, so older app versions still open the design (they
/// see the first layer only). Designs with several layers, or a named or hidden one, are
/// version 3 and list every layer in `layers`.
public struct PotData: Codable, Equatable, Hashable, Sendable {
  public var app = "pottery-planner"
  public var version = 2
  public var units = "fired cm"
  public var shrink: Double
  public var wall: Double
  public var floor: Double
  public var fill: Double
  public var density: Double
  public var trim: Double
  public var pts: [Anchor]
  /// Left out of the JSON when the first layer has no trim outline.
  public var trimPts: [Anchor]?
  /// true while a drawn outline is switched off; left out otherwise.
  public var trimOff: Bool?
  /// Every layer, first one included; left out for a single plain layer.
  public var layers: [LayerData]?

  public init(_ d: Design) {
    let f = LayerData(d.layers[0])
    shrink = f.shrink; wall = f.wall; floor = f.floor; fill = f.fill
    density = f.density; trim = f.trim; pts = f.pts; trimPts = f.trimPts; trimOff = f.trimOff
    if d.needsLayers {
      version = 3
      layers = d.layers.map(LayerData.init)
    }
  }

  enum CodingKeys: String, CodingKey { case app, version, units, name, shrink, wall, floor, fill, density, trim, pts, trimPts, trimOff, layers }

  // Decode leniently, through sanitize, so odd values from any client can't break the app.
  public init(from decoder: Decoder) throws {
    let any = try JSONValue(from: decoder)
    var dict = any.foundation as? [String: Any] ?? [:]
    dict["name"] = "x"
    guard let d = Design.sanitize(dict) else {
      throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a pot design"))
    }
    self.init(d)
  }

  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try write(&c)
  }

  func write(_ c: inout KeyedEncodingContainer<CodingKeys>) throws {
    try c.encode(app, forKey: .app)
    try c.encode(version, forKey: .version)
    try c.encode(units, forKey: .units)
    try c.encode(shrink, forKey: .shrink)
    try c.encode(wall, forKey: .wall)
    try c.encode(floor, forKey: .floor)
    try c.encode(fill, forKey: .fill)
    try c.encode(density, forKey: .density)
    try c.encode(trim, forKey: .trim)
    try c.encode(pts, forKey: .pts)
    try c.encodeIfPresent(trimPts, forKey: .trimPts)
    try c.encodeIfPresent(trimOff, forKey: .trimOff)
    try c.encodeIfPresent(layers, forKey: .layers)
  }

  public func design(named name: String) -> Design {
    let first = PotLayer(shrink: shrink, wall: wall, floor: floor, fill: fill, density: density, trim: trim,
                         pts: pts, trimPts: trimPts ?? [], trimOff: trimOff ?? false)
    let all = layers.map { $0.map(\.layer) } ?? [first]
    return Design(name: name.isEmpty ? Design.defaultName : name, layers: all.isEmpty ? [first] : all)
  }
}

/// A .pot.json file: the design's data plus its name.
public struct PotFile: Encodable {
  public var name: String
  public var data: PotData

  public init(_ d: Design) { name = d.name; data = PotData(d) }

  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: PotData.CodingKeys.self)
    try data.write(&c)
    try c.encode(name, forKey: .name)
  }

  public func json() throws -> Data {
    let e = JSONEncoder()
    e.outputFormatting = [.prettyPrinted, .sortedKeys]
    return try e.encode(self)
  }
}

/// Any JSON value, for decoding loosely typed data.
public enum JSONValue: Decodable {
  case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

  public init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if c.decodeNil() { self = .null }
    else if let n = try? c.decode(Double.self) { self = .number(n) }
    else if let b = try? c.decode(Bool.self) { self = .bool(b) }
    else if let s = try? c.decode(String.self) { self = .string(s) }
    else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
    else { self = .object(try c.decode([String: JSONValue].self)) }
  }

  var foundation: Any {
    switch self {
    case .null: return NSNull()
    case .bool(let b): return b ? 1.0 : 0.0
    case .number(let n): return n
    case .string(let s): return s
    case .array(let a): return a.map(\.foundation)
    case .object(let o): return o.mapValues(\.foundation)
    }
  }
}
