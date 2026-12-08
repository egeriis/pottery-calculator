import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import PotteryKit

/// A designs table that behaves like the real one: newest edit wins, and
/// server_updated_at is set on every accepted write.
final class FakeRemote: DesignRemote, @unchecked Sendable {
  var rows: [UUID: RemoteRow] = [:]
  var offline = false
  private var tick: Int64 = Timestamp.parse("2026-12-08T00:00:00Z")!

  func upsert(_ list: [RemoteRow]) async throws {
    if offline { throw URLError(.notConnectedToInternet) }
    for var r in list {
      if let old = rows[r.id], Timestamp.parse(r.updated_at)! < Timestamp.parse(old.updated_at)! { continue }
      tick += 1
      r.server_updated_at = Timestamp.format(tick).replacingOccurrences(of: "Z", with: "456+00:00")
      rows[r.id] = r
    }
  }

  func fetch(since: String?, limit: Int) async throws -> [RemoteRow] {
    if offline { throw URLError(.notConnectedToInternet) }
    let s = since.flatMap { Timestamp.parse($0) } ?? .min
    return rows.values
      .filter { Timestamp.parse($0.server_updated_at)! >= s }
      .sorted { Timestamp.parse($0.server_updated_at)! < Timestamp.parse($1.server_updated_at)! }
      .prefix(limit).map { $0 }
  }
}

final class SyncTests: XCTestCase {
  func testTimestamps() {
    XCTAssertEqual(Timestamp.parse("2026-12-08T01:40:43.123456+00:00"), Timestamp.parse("2026-12-08T01:40:43.123Z"))
    XCTAssertEqual(Timestamp.parse("2026-12-08T02:40:43+01:00"), Timestamp.parse("2026-12-08T01:40:43Z"))
    let ms = Timestamp.now()
    XCTAssertEqual(Timestamp.parse(Timestamp.format(ms)), ms)
  }

  func testRowsAlwaysSendDeletedAt() throws {
    let row = RemoteRow(id: UUID(), name: "x", data: PotData(.default), updated_at: "2026-12-08T00:00:00.000Z", deleted_at: nil, server_updated_at: "x")
    let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(row)) as? [String: Any])
    XCTAssertTrue(json.keys.contains("deleted_at"))
    XCTAssertFalse(json.keys.contains("server_updated_at"))
  }

  @MainActor
  func testTwoDevices() async throws {
    let server = FakeRemote()
    let web = SyncEngine(library: Library(fileURL: nil), remote: server)
    let phone = SyncEngine(library: Library(fileURL: nil), remote: server)

    var mug = Design.default; mug.name = "Mug"
    let id = web.library.create(mug)
    await web.setUser("u1")
    await phone.setUser("u1")
    XCTAssertEqual(phone.library.record(id)?.name, "Mug")
    XCTAssertEqual(phone.library.design(id), web.library.design(id))

    // phone edits offline, web edits later: web's newer edit wins everywhere
    server.offline = true
    phone.library.rename(id, to: "Phone name")
    await phone.syncNow()
    XCTAssertEqual(phone.status, .offline)
    XCTAssertTrue(phone.library.record(id)!.dirty)
    try await Task.sleep(nanoseconds: 5_000_000)
    server.offline = false
    web.library.rename(id, to: "Web name")
    await web.syncNow()
    await phone.syncNow()
    await web.syncNow()
    XCTAssertEqual(phone.library.record(id)?.name, "Web name")
    XCTAssertEqual(web.library.record(id)?.name, "Web name")
    XCTAssertEqual(server.rows[id]?.name, "Web name")

    // duplicate on the phone, delete the original on the web
    let copy = try XCTUnwrap(phone.library.duplicate(id))
    await phone.syncNow()
    web.library.remove(id)
    await web.syncNow()
    await phone.syncNow()
    XCTAssertNil(phone.library.record(id))
    XCTAssertEqual(web.library.record(copy)?.name, "Web name copy")
    XCTAssertEqual(phone.library.designs.map(\.id), web.library.designs.map(\.id))

    // signing out leaves nothing of the account on the device
    await phone.signOut()
    XCTAssertTrue(phone.library.designs.isEmpty)
    XCTAssertNil(phone.library.owner)
    XCTAssertEqual(phone.status, .signedOut)
  }
}
