import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking // URLError on Linux
#endif

/// The server side of sync. The app implements it with Supabase; tests use a fake.
public protocol DesignRemote: Sendable {
  func upsert(_ rows: [RemoteRow]) async throws
  /// Rows with server_updated_at at or after `since` (all rows when nil), oldest first.
  func fetch(since: String?, limit: Int) async throws -> [RemoteRow]
}

public enum SyncStatus: Equatable, Sendable {
  case signedOut, idle, syncing, synced(Date), offline, failed(String)
}

/// Two-way sync between the local library and the server, matching web/src/sync.js.
/// Push local changes first, then pull what changed on the server since the last pull.
/// Conflicts go to the newest edit: the database ignores uploads older than what it has,
/// and the library ignores downloads older than its own copy.
@MainActor
public final class SyncEngine {
  public let library: Library
  private let remote: DesignRemote
  private var running: Task<Void, Never>?
  private var again = false
  private var scheduled: Task<Void, Never>?
  public private(set) var userID: String?
  public private(set) var status: SyncStatus = .signedOut { didSet { onStatus?(status) } }
  public var onStatus: ((SyncStatus) -> Void)?

  static let pullOverlapMs: Int64 = 5 * 60 * 1000
  static let page = 500

  public init(library: Library, remote: DesignRemote) {
    self.library = library
    self.remote = remote
  }

  public func setUser(_ id: String?) async {
    if let id {
      userID = id
      library.adopt(owner: id)
      await syncNow()
    } else {
      userID = nil
      status = .signedOut
    }
  }

  /// Upload what's waiting (best effort), then forget the account on this device.
  public func signOut() async {
    if userID != nil { await syncNow() }
    scheduled?.cancel()
    userID = nil
    library.signOut()
    status = .signedOut
  }

  /// Debounced: call after every local edit.
  public func schedule(after seconds: Double = 2) {
    scheduled?.cancel()
    scheduled = Task { [weak self] in
      try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
      guard !Task.isCancelled else { return }
      await self?.syncNow()
    }
  }

  public func syncNow() async {
    if let running {
      again = true
      await running.value
      return
    }
    let task = Task { [weak self] in
      guard let self else { return }
      repeat {
        self.again = false
        await self.run()
      } while self.again
    }
    running = task
    await task.value
    running = nil
  }

  private func run() async {
    guard userID != nil else { return }
    status = .syncing
    do {
      try await push()
      try await pull()
      status = .synced(Date())
    } catch {
      if let e = error as? URLError, [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost].contains(e.code) {
        status = .offline
      } else {
        status = .failed(error.localizedDescription)
      }
    }
  }

  private func push() async throws {
    let pending = library.pending()
    guard !pending.isEmpty else { return }
    let rows = pending.map {
      RemoteRow(id: $0.id, name: $0.name, data: $0.data,
                updated_at: Timestamp.format($0.updatedAt), deleted_at: $0.deletedAt.map { Timestamp.format($0) })
    }
    var i = 0
    while i < rows.count {
      try await remote.upsert(Array(rows[i..<min(i + Self.page, rows.count)]))
      i += Self.page
    }
    for d in pending { library.markClean(d.id, updatedAt: d.updatedAt) }
  }

  private func pull() async throws {
    var cursor = library.cursor
    var since = cursor.flatMap { Timestamp.parse($0) }.map { Timestamp.format($0 - Self.pullOverlapMs) }
    while true {
      let rows = try await remote.fetch(since: since, limit: Self.page)
      guard let last = rows.last?.server_updated_at else { break }
      if cursor == nil || (Timestamp.parse(last) ?? 0) > (cursor.flatMap { Timestamp.parse($0) } ?? 0) { cursor = last }
      library.applyRemote(rows, cursor: cursor)
      if rows.count < Self.page { break }
      if since == last { break } // a whole page with the same time: stop rather than loop
      since = last
    }
  }
}
