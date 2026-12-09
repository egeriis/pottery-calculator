import PotteryKit
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
  @Environment(AppModel.self) private var model
  @AppStorage("volUnit") private var volUnit = VolumeUnit.ml
  @AppStorage("wUnit") private var wUnit = WeightUnit.g
  @State private var path: [UUID] = []
  @State private var renaming: DesignRecord?
  @State private var newName = ""
  @State private var deleting: DesignRecord?
  @State private var showAccount = false
  @State private var importing = false
  @State private var importError: String?

  var body: some View {
    NavigationStack(path: $path) {
      List {
        ForEach(model.designs) { rec in
          NavigationLink(value: rec.id) { row(rec) }
            .swipeActions(edge: .trailing) {
              Button(role: .destructive) { deleting = rec } label: { Label("Delete", systemImage: "trash") }
              Button { model.duplicate(rec.id) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                .tint(.gray)
            }
            .contextMenu {
              Button { newName = rec.name; renaming = rec } label: { Label("Rename", systemImage: "pencil") }
              Button { model.duplicate(rec.id) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
              Button(role: .destructive) { deleting = rec } label: { Label("Delete", systemImage: "trash") }
            }
        }
      }
      .overlay {
        if model.designs.isEmpty {
          ContentUnavailableView {
            Label("No designs", systemImage: "cup.and.saucer")
          } description: {
            Text("Start a design, or import a .pot.json file.")
          } actions: {
            Button("New design") { path.append(model.create()) }.buttonStyle(.borderedProminent)
          }
        }
      }
      .refreshable { await model.syncNow() }
      .task {
        guard Screenshots.scene != nil, let first = model.designs.first else { return }
        if Screenshots.opensEditor { path = [first.id] }
        if Screenshots.deleteDialog { deleting = first }
      }
      .navigationTitle("Library")
      .navigationDestination(for: UUID.self) { id in EditorView(id: id) }
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          if model.syncAvailable {
            Button { showAccount = true } label: { Image(systemName: model.statusSymbol) }
              .accessibilityLabel(model.isSignedIn ? "Account and sync" : "Sign in")
          }
        }
        ToolbarItem(placement: .topBarTrailing) {
          Menu {
            Button { importing = true } label: { Label("Import .pot.json files", systemImage: "square.and.arrow.down") }
            Picker("Volume", selection: $volUnit) {
              Text("ml").tag(VolumeUnit.ml); Text("fl oz").tag(VolumeUnit.floz)
            }
            Picker("Weight", selection: $wUnit) {
              Text("g").tag(WeightUnit.g); Text("lbs").tag(WeightUnit.lb)
            }
          } label: { Image(systemName: "ellipsis.circle") }
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button { path.append(model.create()) } label: { Image(systemName: "plus") }
            .accessibilityLabel("New design")
        }
      }
      .alert("Rename design", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
        TextField("Name", text: $newName)
        Button("Cancel", role: .cancel) { renaming = nil }
        Button("Rename") { if let r = renaming { model.rename(r.id, to: newName) }; renaming = nil }
      }
      .confirmationDialog(
        "Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
        titleVisibility: .visible
      ) {
        Button("Delete", role: .destructive) {
          if let d = deleting { path.removeAll { $0 == d.id }; model.delete(d.id) }
          deleting = nil
        }
      } message: { Text("It's removed from all your devices.") }
      .fileImporter(isPresented: $importing, allowedContentTypes: [.json], allowsMultipleSelection: true) { result in
        importFiles(result)
      }
      .alert("Couldn't import", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
        Button("OK", role: .cancel) {}
      } message: { Text(importError ?? "") }
      .sheet(isPresented: $showAccount) { AccountView() }
      .onOpenURL { url in importFiles(.success([url])) }
    }
  }

  private func row(_ rec: DesignRecord) -> some View {
    let d = rec.design
    let t = d.totals()
    let summary = d.layers.count > 1
      ? "\(d.layers.count) layers · \(Format.weight(t.clay, wUnit)) clay"
      : "\(Format.volume(t.capacity, volUnit)) · \(Format.weight(t.clay, wUnit)) clay"
    return VStack(alignment: .leading, spacing: 3) {
      Text(rec.name).font(.headline)
      Text(summary)
        .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
      HStack(spacing: 4) {
        Text(Date(timeIntervalSince1970: TimeInterval(rec.updatedAt) / 1000).formatted(date: .abbreviated, time: .shortened))
        if rec.dirty && model.isSignedIn { Text("· not synced yet") }
      }
      .font(.caption).foregroundStyle(.tertiary)
    }
    .padding(.vertical, 2)
  }

  private func importFiles(_ result: Result<[URL], Error>) {
    guard case .success(let urls) = result else { return }
    var last: UUID?
    var bad = 0
    for url in urls {
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      if let data = try? Data(contentsOf: url), let d = Design.fromJSON(data) { last = model.create(d) } else { bad += 1 }
    }
    if let last { path = [last] }
    if bad > 0 { importError = bad == 1 ? "That file doesn't look like a saved pot design." : "\(bad) files didn't look like saved pot designs." }
  }
}
