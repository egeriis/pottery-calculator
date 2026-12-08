import Foundation

/// Milliseconds since 1970, and parsing/formatting of the ISO times Postgres and the website use.
public enum Timestamp {
  public static func now() -> Int64 { Int64((Date().timeIntervalSince1970 * 1000).rounded(.down)) }

  /// "2026-12-08T01:40:43.123Z" — the form the website writes.
  public static func format(_ ms: Int64) -> String {
    let secs = ms >= 0 ? ms / 1000 : (ms - 999) / 1000
    let frac = ms - secs * 1000
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date(timeIntervalSince1970: TimeInterval(secs)))
    return String(format: "%04ld-%02ld-%02ldT%02ld:%02ld:%02ld.%03ldZ", c.year!, c.month!, c.day!, c.hour!, c.minute!, c.second!, Int(frac))
  }

  /// Accepts "2026-12-08T01:40:43Z", "…43.123456+00:00", "2026-12-08 01:40:43.1+01:00" and the like.
  public static func parse(_ s: String?) -> Int64? {
    guard let s, s.count >= 19 else { return nil }
    let chars = Array(s.utf8)
    func int(_ from: Int, _ len: Int) -> Int? {
      guard from + len <= chars.count else { return nil }
      var v = 0
      for i in from..<(from + len) {
        let c = chars[i]
        guard c >= 48 && c <= 57 else { return nil }
        v = v * 10 + Int(c - 48)
      }
      return v
    }
    guard let y = int(0, 4), let mo = int(5, 2), let d = int(8, 2),
          let h = int(11, 2), let mi = int(14, 2), let sec = int(17, 2) else { return nil }
    var i = 19
    var ms = 0
    if i < chars.count && chars[i] == UInt8(ascii: ".") {
      i += 1
      var digits = 0
      while i < chars.count, chars[i] >= 48, chars[i] <= 57 {
        if digits < 3 { ms = ms * 10 + Int(chars[i] - 48) }
        digits += 1; i += 1
      }
      for _ in 0..<max(0, 3 - digits) { ms *= 10 }
    }
    var offset = 0
    if i < chars.count {
      let sign = chars[i]
      if sign == UInt8(ascii: "+") || sign == UInt8(ascii: "-") {
        guard let oh = int(i + 1, 2) else { return nil }
        let om = int(i + 4, 2) ?? int(i + 3, 2) ?? 0
        offset = (oh * 60 + om) * 60 * (sign == UInt8(ascii: "+") ? 1 : -1)
      }
    }
    var comps = DateComponents()
    comps.year = y; comps.month = mo; comps.day = d; comps.hour = h; comps.minute = mi; comps.second = sec
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    guard let date = cal.date(from: comps) else { return nil }
    return (Int64(date.timeIntervalSince1970) - Int64(offset)) * 1000 + Int64(ms)
  }
}

/// One design in the library, as stored on the device.
public struct DesignRecord: Codable, Identifiable, Equatable, Sendable {
  public var id: UUID
  public var name: String
  public var data: PotData
  /// When it was last edited on any device (ms). The newest edit wins a conflict.
  public var updatedAt: Int64
  /// When it was deleted (ms). Kept as a tombstone so the delete reaches other devices.
  public var deletedAt: Int64?
  /// The change still has to be uploaded.
  public var dirty: Bool

  public var design: Design { data.design(named: name) }
}

/// A row of the Supabase `designs` table.
public struct RemoteRow: Codable, Sendable {
  public var id: UUID
  public var name: String
  public var data: PotData
  public var updated_at: String
  public var deleted_at: String?
  public var server_updated_at: String?

  public init(id: UUID, name: String, data: PotData, updated_at: String, deleted_at: String?, server_updated_at: String? = nil) {
    self.id = id; self.name = name; self.data = data
    self.updated_at = updated_at; self.deleted_at = deleted_at; self.server_updated_at = server_updated_at
  }

  // Every uploaded row must have the same keys, so deleted_at is always sent, even as null,
  // and server_updated_at is never sent (the database sets it).
  enum CodingKeys: String, CodingKey { case id, name, data, updated_at, deleted_at, server_updated_at }
  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(id.uuidString.lowercased(), forKey: .id)
    try c.encode(name, forKey: .name)
    try c.encode(data, forKey: .data)
    try c.encode(updated_at, forKey: .updated_at)
    try c.encode(deleted_at, forKey: .deleted_at)
  }
}

/// The design library, saved as a JSON file so it works offline and signed out.
@MainActor
public final class Library {
  struct Stored: Codable {
    var designs: [DesignRecord] = []
    var cursor: String?
    var owner: String?
  }

  private var db: Stored
  private let fileURL: URL?
  private var lastStamp: Int64 = 0
  /// Called after every change. `remote` is true when the change came from another device.
  public var onChange: ((_ remote: Bool) -> Void)?

  /// `fileURL` nil keeps the library in memory only (tests).
  public init(fileURL: URL?) {
    self.fileURL = fileURL
    if let fileURL, let data = try? Data(contentsOf: fileURL), let s = try? JSONDecoder().decode(Stored.self, from: data) {
      db = s
    } else {
      db = Stored()
    }
  }

  public static func defaultFileURL() -> URL {
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("library.json")
  }

  private func save(remote: Bool = false) {
    if let fileURL, let data = try? JSONEncoder().encode(db) {
      try? data.write(to: fileURL, options: .atomic)
    }
    onChange?(remote)
  }

  // Strictly increasing edit times, so two quick edits never tie.
  private func stamp() -> Int64 {
    lastStamp = max(Timestamp.now(), lastStamp + 1)
    return lastStamp
  }

  private func index(_ id: UUID) -> Int? { db.designs.firstIndex { $0.id == id } }

  // MARK: Library actions

  /// Designs that aren't deleted, most recently edited first.
  public var designs: [DesignRecord] {
    db.designs.filter { $0.deletedAt == nil }.sorted { $0.updatedAt > $1.updatedAt }
  }

  public func record(_ id: UUID) -> DesignRecord? {
    guard let i = index(id), db.designs[i].deletedAt == nil else { return nil }
    return db.designs[i]
  }

  public func design(_ id: UUID) -> Design? { record(id)?.design }

  @discardableResult
  public func create(_ design: Design = .default) -> UUID {
    let rec = DesignRecord(id: UUID(), name: design.name, data: PotData(design), updatedAt: stamp(), deletedAt: nil, dirty: true)
    db.designs.append(rec)
    save()
    return rec.id
  }

  /// Store an edit. Does nothing when the design didn't actually change.
  public func update(_ id: UUID, _ design: Design) {
    guard let i = index(id), db.designs[i].deletedAt == nil else { return }
    let name = design.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Design.defaultName : design.name
    let data = PotData(design)
    if db.designs[i].name == name && db.designs[i].data == data { return }
    db.designs[i].name = name
    db.designs[i].data = data
    db.designs[i].updatedAt = stamp()
    db.designs[i].dirty = true
    save()
  }

  public func rename(_ id: UUID, to name: String) {
    guard var d = design(id) else { return }
    let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
    d.name = t.isEmpty ? Design.defaultName : t
    update(id, d)
  }

  @discardableResult
  public func duplicate(_ id: UUID) -> UUID? {
    guard var d = design(id) else { return nil }
    d.name += " copy"
    return create(d)
  }

  public func remove(_ id: UUID) {
    guard let i = index(id), db.designs[i].deletedAt == nil else { return }
    db.designs[i].deletedAt = stamp()
    db.designs[i].updatedAt = stamp()
    db.designs[i].dirty = true
    save()
  }

  // MARK: Used by sync

  public var owner: String? { db.owner }
  public var cursor: String? { db.cursor }
  public var hasPending: Bool { db.designs.contains { $0.dirty } }

  /// A different account signed in on this device: start over from the server copy.
  /// Designs made while signed out are kept and adopted by the account.
  public func adopt(owner: String) {
    if let current = db.owner, current != owner {
      db.designs = []
      db.cursor = nil
    }
    db.owner = owner
    save(remote: true)
  }

  /// Signing out leaves nothing of the account on this device.
  public func signOut() {
    db = Stored()
    save(remote: true)
  }

  public func pending() -> [DesignRecord] { db.designs.filter(\.dirty) }

  public func markClean(_ id: UUID, updatedAt: Int64) {
    guard let i = index(id), db.designs[i].updatedAt == updatedAt else { return }
    db.designs[i].dirty = false
    save()
  }

  /// Merge rows from the server: the newer edit wins. Returns the ids that changed here.
  @discardableResult
  public func applyRemote(_ rows: [RemoteRow], cursor: String?) -> [UUID] {
    var changed: [UUID] = []
    for r in rows {
      guard let updated = Timestamp.parse(r.updated_at) else { continue }
      let rec = DesignRecord(id: r.id, name: r.name, data: r.data, updatedAt: updated,
                             deletedAt: Timestamp.parse(r.deleted_at), dirty: false)
      if let i = index(r.id) {
        if db.designs[i].updatedAt >= updated { continue }
        db.designs[i] = rec
      } else {
        db.designs.append(rec)
      }
      changed.append(r.id)
    }
    if let cursor { db.cursor = cursor }
    // tombstones the server already has can go after a while
    let cutoff = Timestamp.now() - 90 * 86_400_000
    db.designs.removeAll { d in d.deletedAt.map { $0 < cutoff && !d.dirty } ?? false }
    save(remote: !changed.isEmpty)
    return changed
  }
}
