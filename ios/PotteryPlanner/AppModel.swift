import Foundation
import Observation
import PotteryKit
import Supabase

/// App-wide state: the library, sign-in and sync.
@Observable
@MainActor
final class AppModel {
  let library: Library
  let supabase: SupabaseClient?
  private let sync: SyncEngine?

  /// Bumped on every library change, so views that read it refresh.
  private(set) var revision = 0
  /// Bumped when a change arrives from another device.
  private(set) var remoteRevision = 0
  private(set) var status: SyncStatus = .signedOut
  private(set) var userEmail: String?
  private(set) var isSignedIn = false

  var syncAvailable: Bool { supabase != nil }

  init() {
    if Screenshots.scene != nil {
      library = Library(fileURL: Screenshots.libraryURL())
      Screenshots.seed(library)
    } else {
      library = Library(fileURL: Library.defaultFileURL())
      if library.designs.isEmpty { library.create() }
    }

    // Set in Config/Secrets.xcconfig, passed through Info.plist.
    let info = Bundle.main.infoDictionary ?? [:]
    let host = (info["SupabaseHost"] as? String ?? "").trimmingCharacters(in: .whitespaces)
    let key = (info["SupabasePublishableKey"] as? String ?? "").trimmingCharacters(in: .whitespaces)
    if Screenshots.scene == nil, !host.isEmpty, !host.contains("$("), !key.isEmpty, !key.contains("$("), let url = URL(string: "https://\(host)") {
      let client = SupabaseClient(
        supabaseURL: url, supabaseKey: key,
        options: SupabaseClientOptions(auth: .init(emitLocalSessionAsInitialSession: true))
      )
      supabase = client
      sync = SyncEngine(library: library, remote: SupabaseRemote(client: client))
    } else {
      supabase = nil
      sync = nil
    }

    library.onChange = { [weak self] remote in
      guard let self else { return }
      self.revision += 1
      if remote { self.remoteRevision += 1 }
    }
    sync?.onStatus = { [weak self] s in self?.status = s }
    if let supabase { Task { await self.listen(to: supabase) } }
  }

  private func listen(to client: SupabaseClient) async {
    for await (_, session) in client.auth.authStateChanges {
      let id = session?.user.id.uuidString.lowercased()
      userEmail = session?.user.email
      isSignedIn = id != nil
      if id != sync?.userID { await sync?.setUser(id) }
    }
  }

  // MARK: Library actions

  var designs: [DesignRecord] { _ = revision; return library.designs }

  func design(_ id: UUID) -> Design? { library.design(id) }

  func update(_ id: UUID, _ design: Design) {
    library.update(id, design)
    sync?.schedule()
  }

  @discardableResult
  func create(_ design: Design = .default) -> UUID {
    let id = library.create(design)
    sync?.schedule(after: 0.5)
    return id
  }

  func rename(_ id: UUID, to name: String) { library.rename(id, to: name); sync?.schedule(after: 0.5) }

  @discardableResult
  func duplicate(_ id: UUID) -> UUID? {
    let new = library.duplicate(id)
    sync?.schedule(after: 0.5)
    return new
  }

  func delete(_ id: UUID) { library.remove(id); sync?.schedule(after: 0.5) }

  func syncNow() async { await sync?.syncNow() }

  // MARK: Sign-in

  func signOut() async {
    await sync?.signOut()
    try? await supabase?.auth.signOut()
    if library.designs.isEmpty { library.create() }
  }

  var statusText: String {
    switch status {
    case .signedOut: return "Not signed in"
    case .idle: return "Signed in"
    case .syncing: return "Syncing…"
    case .synced(let d): return "Synced \(d.formatted(date: .omitted, time: .shortened))"
    case .offline: return "Offline. Changes are saved on this iPhone and sync later."
    case .failed(let msg): return "Sync problem: \(msg)"
    }
  }

  var statusSymbol: String {
    switch status {
    case .signedOut: return "person.crop.circle"
    case .idle, .synced: return "checkmark.icloud"
    case .syncing: return "arrow.triangle.2.circlepath.icloud"
    case .offline: return "icloud.slash"
    case .failed: return "exclamationmark.icloud"
    }
  }
}

/// The `designs` table through Supabase.
struct SupabaseRemote: DesignRemote {
  let client: SupabaseClient

  func upsert(_ rows: [RemoteRow]) async throws {
    try await client.from("designs").upsert(rows, onConflict: "id", returning: .minimal).execute()
  }

  func fetch(since: String?, limit: Int) async throws -> [RemoteRow] {
    var q = client.from("designs").select("id,name,data,updated_at,deleted_at,server_updated_at")
    if let since { q = q.gte("server_updated_at", value: since) }
    return try await q
      .order("server_updated_at", ascending: true)
      .order("id", ascending: true)
      .limit(limit)
      .execute()
      .value
  }
}
