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

public struct Design: Equatable, Hashable, Sendable {
  public var name: String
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

  public init(name: String, shrink: Double, wall: Double, floor: Double, fill: Double, density: Double, trim: Double, pts: [Anchor], trimPts: [Anchor] = [], trimOff: Bool = false) {
    self.name = name; self.shrink = shrink; self.wall = wall; self.floor = floor
    self.fill = fill; self.density = density; self.trim = trim; self.pts = pts; self.trimPts = trimPts
    self.trimOff = trimOff
  }

  public static let defaultName = "Untitled pot"
  public static let maxWallPoints = 5
  public static let maxTrimPoints = 5

  /// True when there is a trim outline and it's switched on.
  public var hasTrimOutline: Bool { trimPts.count >= 2 && !trimOff }
  /// True when an outline has been drawn, on or off.
  public var hasDrawnTrimOutline: Bool { trimPts.count >= 2 }

  public static let `default` = Design(
    name: defaultName, shrink: 12, wall: 0.55, floor: 0.7, fill: 1.0, density: 1.9, trim: 10,
    pts: Geometry.withAutoHandles([(3.8, 0), (4.4, 3), (4.3, 7), (4.0, 10)])
  )
}

// MARK: - Reading designs leniently (same rules as sanitize() in web/src/geometry.js)

extension Design {
  /// Builds a clean design from a decoded JSON object (from JSONSerialization), or nil if it
  /// doesn't look like a pot design. Matches the website's sanitize().
  public static func sanitize(_ any: Any?) -> Design? {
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
    let off = (o["trimOff"] as? Bool) ?? ((num(o["trimOff"]) ?? 0) == 1)
    let d = Design.default
    let name = (o["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? defaultName
    return Design(
      name: name,
      shrink: num(o["shrink"]) ?? d.shrink, wall: num(o["wall"]) ?? d.wall, floor: num(o["floor"]) ?? d.floor,
      fill: num(o["fill"]) ?? d.fill, density: num(o["density"]) ?? d.density, trim: num(o["trim"]) ?? d.trim,
      pts: pts, trimPts: trimPts, trimOff: !trimPts.isEmpty && off
    )
  }

  public static func fromJSON(_ data: Data) -> Design? {
    sanitize(try? JSONSerialization.jsonObject(with: data))
  }
}

// MARK: - Writing designs

/// The design without its name: what the database keeps in designs.data.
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
  /// Left out of the JSON when the design has no trim outline.
  public var trimPts: [Anchor]?
  /// true while a drawn outline is switched off; left out otherwise.
  public var trimOff: Bool?

  public init(_ d: Design) {
    shrink = d.shrink; wall = d.wall; floor = d.floor; fill = d.fill
    density = d.density; trim = d.trim; pts = d.pts
    trimPts = d.hasDrawnTrimOutline ? d.trimPts : nil
    trimOff = d.hasDrawnTrimOutline && d.trimOff ? true : nil
  }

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

  public func design(named name: String) -> Design {
    Design(name: name.isEmpty ? Design.defaultName : name, shrink: shrink, wall: wall, floor: floor,
           fill: fill, density: density, trim: trim, pts: pts, trimPts: trimPts ?? [], trimOff: trimOff ?? false)
  }
}

/// A .pot.json file.
public struct PotFile: Encodable {
  public var app = "pottery-planner"
  public var version = 2
  public var units = "fired cm"
  public var name: String
  public var shrink, wall, floor, fill, density, trim: Double
  public var pts: [Anchor]
  public var trimPts: [Anchor]?
  public var trimOff: Bool?

  public init(_ d: Design) {
    name = d.name; shrink = d.shrink; wall = d.wall; floor = d.floor
    fill = d.fill; density = d.density; trim = d.trim; pts = d.pts
    trimPts = d.hasDrawnTrimOutline ? d.trimPts : nil
    trimOff = d.hasDrawnTrimOutline && d.trimOff ? true : nil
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
