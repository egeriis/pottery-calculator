import PotteryKit
import SwiftUI
import UniformTypeIdentifiers

/// The open design and how it's shown. Edits go to the selected layer.
@Observable
@MainActor
final class EditorModel {
  var design: Design { didSet { cached = nil } }
  /// The selected layer, an index into design.layers.
  var active = 0 { didSet { cached = nil } }
  /// The selected point: an index into the wall, or into the trim outline when selLine is .trim.
  var selected = -1
  var selLine: PotLayer.Line = .wall
  var editing = false
  var dragging = false
  var fired = true {
    // the trim outline is only shown and edited in the Thrown view
    didSet { if fired && selLine == .trim { select(.wall, -1) } }
  }
  @ObservationIgnored private var cached: Results?

  init(design: Design) { self.design = design }

  /// The selected layer, which the canvas, results and form show and edit.
  var layer: PotLayer {
    get { design.layers[min(active, design.layers.count - 1)] }
    set { design.layers[min(active, design.layers.count - 1)] = newValue }
  }

  var results: Results {
    if let cached { return cached }
    let r = Geometry.compute(layer)
    cached = r
    return r
  }
  var kThrown: Double { Geometry.shrinkFactor(layer) }
  /// Scale from stored (fired) sizes to the sizes being shown.
  var k: Double { fired ? 1 : kThrown }
  var kGhost: Double { fired ? kThrown : 1 }

  func select(_ line: PotLayer.Line, _ i: Int) { selLine = line; selected = i }
  /// The outline the selection is on.
  var selAnchors: [PotteryKit.Anchor] { shown(selLine) }
  /// The trim outline is the clay as thrown, so it's only drawn and edited in the Thrown view.
  var showTrim: Bool { !fired && layer.hasTrimOutline }
  /// An outline's points as drawn now: none for the trim outline in the Fired view.
  func shown(_ line: PotLayer.Line) -> [PotteryKit.Anchor] { line == .trim && fired ? [] : layer.anchors(line) }

  /// The other layers that are shown, with their results, drawn behind the selected one.
  var others: [(i: Int, layer: PotLayer, r: Results)] {
    let key = design.layers.enumerated().map { $0.offset == active ? nil : $0.element }
    if let c = othersCache, c.key == key { return c.value }
    var value: [(i: Int, layer: PotLayer, r: Results)] = []
    for (i, l) in design.layers.enumerated() where i != active && !l.hidden {
      value.append((i: i, layer: l, r: Geometry.compute(l)))
    }
    othersCache = (key, value)
    return value
  }
  @ObservationIgnored private var othersCache: (key: [PotLayer?], value: [(i: Int, layer: PotLayer, r: Results)])?

  // MARK: Layers

  func setActive(_ i: Int) {
    guard design.layers.indices.contains(i), i != active else { return }
    active = i
    select(.wall, -1)
  }

  var canAddLayer: Bool { design.layers.count < Design.maxLayers }

  func addLayer() {
    guard canAddLayer else { return }
    design.layers.append(layer.newLayer())
    active = design.layers.count - 1
    select(.wall, -1)
  }

  func removeLayer(_ i: Int) {
    guard design.layers.count > 1, design.layers.indices.contains(i) else { return }
    design.layers.remove(at: i)
    active = min(i <= active ? max(0, active - 1) : active, design.layers.count - 1)
    select(.wall, -1)
  }

  /// Hidden layers aren't drawn unless selected. Hiding the selected one moves to the next shown.
  func toggleHidden(_ i: Int) {
    guard design.layers.indices.contains(i) else { return }
    design.layers[i].hidden.toggle()
    if design.layers[i].hidden && i == active,
       let next = design.layers.indices.first(where: { $0 != i && !design.layers[$0].hidden }) {
      setActive(next)
    }
  }

  /// Upside down: the layer is drawn turned over within its own height, rim on the base line,
  /// for forms thrown that way. Its sizes, capacity and clay stay the same.
  func toggleUpsideDown(_ i: Int) {
    guard design.layers.indices.contains(i) else { return }
    design.layers[i].upsideDown.toggle()
  }
}

/// A pot standing on a line: open at the top, or turned over onto its rim. Matches the
/// website's layer orientation icon.
struct OrientationIcon: Shape {
  var upsideDown: Bool
  func path(in rect: CGRect) -> Path {
    let s = min(rect.width, rect.height) / 24
    let P = { (x: Double, y: Double) in CGPoint(x: rect.minX + x * s, y: rect.minY + y * s) }
    var p = Path()
    if upsideDown {
      p.move(to: P(6, 17)); p.addCurve(to: P(12, 6), control1: P(6, 10), control2: P(7.5, 6))
      p.addCurve(to: P(18, 17), control1: P(16.5, 6), control2: P(18, 10))
    } else {
      p.move(to: P(6, 5)); p.addCurve(to: P(12, 16), control1: P(6, 12), control2: P(7.5, 16))
      p.addCurve(to: P(18, 5), control1: P(16.5, 16), control2: P(18, 12))
    }
    p.move(to: P(3.5, 20)); p.addLine(to: P(20.5, 20))
    return p
  }
}

/// Each layer's colour, by position, as on the website (web/src/colors.js). The first is the clay colour.
enum LayerColors {
  static let all: [Color] = [
    .clay,
    Color(red: 0x3e / 255, green: 0x8e / 255, blue: 0x7e / 255),
    Color(red: 0x7b / 255, green: 0x68 / 255, blue: 0xc4 / 255),
    Color(red: 0xc9 / 255, green: 0x93 / 255, blue: 0x2e / 255),
    Color(red: 0xb0 / 255, green: 0x4f / 255, blue: 0x7a / 255),
    Color(red: 0x4f / 255, green: 0x7f / 255, blue: 0xbf / 255),
    Color(red: 0x6c / 255, green: 0x9a / 255, blue: 0x3f / 255),
    Color(red: 0x8a / 255, green: 0x6f / 255, blue: 0x5a / 255),
  ]
  static func color(_ i: Int) -> Color { all[i % all.count] }
}

struct EditorView: View {
  let id: UUID
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @AppStorage("volUnit") private var volUnit = VolumeUnit.ml
  @AppStorage("wUnit") private var wUnit = WeightUnit.g
  @AppStorage("view") private var viewMode = "fired"
  @State private var ed: EditorModel?
  @State private var show3D = false

  init(id: UUID) { self.id = id }

  var body: some View {
    Group {
      if let ed { EditorContent(ed: ed, volUnit: volUnit, wUnit: wUnit, commit: commit) }
      else { ProgressView() }
    }
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if let ed {
        ToolbarItem(placement: .principal) {
          Picker("View", selection: Binding(get: { ed.fired }, set: { ed.fired = $0; viewMode = $0 ? "fired" : "thrown" })) {
            Text("Fired").tag(true); Text("Thrown").tag(false)
          }
          .pickerStyle(.segmented).frame(width: 170)
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button { show3D = true } label: { Image(systemName: "rotate.3d") }
            .accessibilityLabel("3D view")
        }
        ToolbarItem(placement: .topBarTrailing) {
          ShareLink(item: PotExport(design: ed.design), preview: SharePreview(ed.design.name)) {
            Image(systemName: "square.and.arrow.up")
          }
          .accessibilityLabel("Export .pot.json")
        }
      }
      ToolbarItemGroup(placement: .keyboard) {
        Spacer()
        Button("Done") { hideKeyboard() }
      }
    }
    .fullScreenCover(isPresented: $show3D) {
      if let ed { Pot3DView(design: ed.design, fired: ed.fired, cut: Screenshots.scene?.hasPrefix("3d") ?? false) }
    }
    .onAppear {
      guard ed == nil, let d = model.design(id) else { return }
      let m = EditorModel(design: d)
      m.fired = viewMode != "thrown"
      if Screenshots.scene != nil {
        m.editing = true
        if Screenshots.scene == "layers" { m.active = d.layers.count - 1 }
        if Screenshots.scene == "upside-down" || Screenshots.scene == "lift" || Screenshots.scene == "lowered" || Screenshots.scene == "gallery" { m.active = 1 }
        // the trim outline shows in the Thrown view only
        if Screenshots.scene == "trim" || Screenshots.scene == "3d-trim" { m.fired = false }
        if Screenshots.scene == "trim-fired" { m.fired = true }
        if Screenshots.scene == "trim" { m.select(.trim, 1) } else { m.selected = m.layer.pts.count - 1 }
      }
      ed = m
      if Screenshots.scene?.hasPrefix("3d") == true { show3D = true }
    }
    .onChange(of: model.remoteRevision) {
      // a change from another device: show it, unless a finger is on the canvas
      guard let ed, !ed.dragging else { return }
      guard let d = model.design(id) else { dismiss(); return }
      if d != ed.design {
        ed.design = d
        if ed.active >= d.layers.count { ed.active = d.layers.count - 1 }
        if ed.selected >= ed.selAnchors.count { ed.select(.wall, -1) }
      }
    }
  }

  private func commit() {
    guard let ed else { return }
    ed.layer.attachTrim()
    model.update(id, ed.design)
  }
}

private func hideKeyboard() {
  UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

private struct EditorContent: View {
  @Bindable var ed: EditorModel
  @State private var showSizes = Screenshots.scene == "sizes"
  @State private var renamingLayer: Int?
  @State private var layerName = ""
  @State private var deletingLayer: Int?
  let volUnit: VolumeUnit
  let wUnit: WeightUnit
  let commit: () -> Void
  @AppStorage("view") private var viewMode = "fired"

  private static let trimPresets: [(Double, String)] = [
    (0, "None"), (10, "Mug or cylinder · 10%"), (25, "Casserole · 25%"), (50, "Tall jar or vase · 50%"),
    (60, "Bowl · 60%"), (75, "Plate · 75%"), (90, "Teapot with lid and spout · 90%"),
  ]

  var body: some View {
    let r = ed.results
    let kT = ed.kThrown, kp = ed.k
    let clay = Geometry.rawClay(ed.layer, r)
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        TextField("Name", text: Binding(get: { ed.design.name }, set: { ed.design.name = $0 }))
          .font(.title2.weight(.semibold))
          .submitLabel(.done)
          .onSubmit(commit)
          .onChange(of: ed.design.name) { commit() }

        layersBar

        // Results
        HStack(spacing: 0) {
          tile("Capacity, fired", Format.volume(r.brimVol, volUnit), "\(Format.volume(r.fillVol, volUnit)) to fill line")
          Divider().padding(.vertical, 10)
          tile("Raw clay", Format.weight(clay.total, wUnit),
               clay.fromOutline ? "\(Format.weight(clay.inPot, wUnit)) + \(Format.weight(clay.trimmed, wUnit)) trimmed"
               : ed.layer.trim > 0 ? "\(Format.weight(clay.inPot, wUnit)) + \(Format.fx(ed.layer.trim, 0))% trimming"
                                  : "\(Format.volume(clay.wetVolume, volUnit)) of wet clay")
        }
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))
        ForEach(r.warnings, id: \.self) { Text($0).font(.footnote).foregroundStyle(.red) }

        // Canvas
        VStack(spacing: 8) {
          HStack {
            Label { Text(ed.fired ? "fired" : "thrown") } icon: { Rectangle().fill(Color.clay).frame(width: 18, height: 2) }
            Label { Text(ed.fired ? "thrown" : "fired") } icon: {
              Rectangle().stroke(style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])).foregroundStyle(.gray).frame(width: 18, height: 1)
            }
            Spacer()
            Button { showSizes = true } label: { Label("Sizes", systemImage: "ruler") }
              .buttonStyle(.bordered)
              .popover(isPresented: $showSizes) {
                sizesTable(r, kT).foregroundStyle(.primary).presentationCompactAdaptation(.popover)
              }
            Button(ed.editing ? "Done editing" : "Edit shape") {
              ed.editing.toggle()
              if !ed.editing { ed.select(.wall, -1) }
            }
            .buttonStyle(.bordered)
          }
          .font(.caption).foregroundStyle(.secondary)

          // Edge to edge: cancels the scroll content's padding.
          ProfileCanvas(ed: ed, onCommit: commit)
            .frame(height: 540)
            .background(Color(.secondarySystemBackground).opacity(0.5))
            .clipped()
            .overlay(alignment: .topLeading) { if ed.editing { toolPalette.padding(.horizontal, 16).padding(.top, 8) } }
            .padding(.horizontal, -16)

          if ed.editing { pointInfo }
        }

        // Form
        section("Form", badge: ed.fired ? "fired sizes" : "thrown sizes") {
          Grid(horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
              Text("OUTSIDE").font(.caption2.weight(.semibold)).foregroundStyle(.secondary).gridColumnAlignment(.leading)
              Text("INSIDE").font(.caption2.weight(.semibold)).foregroundStyle(Color.water).gridColumnAlignment(.leading)
            }
            GridRow {
              NumberField(label: "Height", unit: "cm", value: r.H * kp) { v in guard v > 0.5 else { return }; ed.layer.setHeight(v / kp); commit() }
              NumberField(label: "Depth", unit: "cm", value: r.depth * kp, inside: true) { v in guard v > 0.1 else { return }; ed.layer.setInside(.depth, v / kp); commit() }
            }
            GridRow {
              NumberField(label: "Rim Ø", unit: "cm", value: ed.layer.pts.last!.x * 2 * kp) { v in guard v >= 0 else { return }; ed.layer.setRimDiameter(v / kp); commit() }
              NumberField(label: "Rim Ø", unit: "cm", value: r.inRimR * 2 * kp, inside: true) { v in guard v >= 0 else { return }; ed.layer.setInside(.rim, v / kp); commit() }
            }
            GridRow {
              NumberField(label: "Widest Ø", unit: "cm", value: r.maxR * 2 * kp) { v in guard v > 0.5 else { return }; ed.layer.setMaxRadius(v / kp / 2); commit() }
              NumberField(label: "Widest Ø", unit: "cm", value: r.inMaxR * 2 * kp, inside: true) { v in guard v > 0.1 else { return }; ed.layer.setInside(.max, v / kp); commit() }
            }
            GridRow {
              NumberField(label: "Base Ø", unit: "cm", value: ed.layer.pts[0].x * 2 * kp) { v in guard v > 0.5 else { return }; ed.layer.setBaseDiameter(v / kp); commit() }
              NumberField(label: "Floor Ø", unit: "cm", value: r.inFloorR * 2 * kp, inside: true) { v in guard v > 0.1 else { return }; ed.layer.setInside(.floor, v / kp); commit() }
            }
            Divider().gridCellColumns(2)
            GridRow {
              NumberField(label: "Wall", unit: "mm", value: ed.layer.wall * 10 * kp) { v in guard v > 0 else { return }; ed.layer.wall = v / kp / 10; commit() }
              NumberField(label: "Floor", unit: "mm", value: ed.layer.floor * 10 * kp) { v in guard v > 0 else { return }; ed.layer.floor = v / kp / 10; commit() }
            }
            GridRow {
              NumberField(label: "Fill line below rim", unit: "cm", value: ed.layer.fill * kp) { v in guard v >= 0 else { return }; ed.layer.fill = v / kp; commit() }
              Color.clear.frame(height: 1)
            }
          }
        }

        // Clay
        section("Clay") {
          Grid(horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
              NumberField(label: "Shrinkage", unit: "%", value: ed.layer.shrink) { v in guard v >= 0 && v < 50 else { return }; ed.layer.shrink = v; commit() }
              NumberField(label: "Wet clay density", unit: "g/cm³", value: ed.layer.density, decimals: 2) { v in guard v > 0 else { return }; ed.layer.density = v; commit() }
            }
            GridRow {
              VStack(alignment: .leading, spacing: 3) {
                Text("Trimming allowance").font(.caption).foregroundStyle(.secondary)
                Menu {
                  ForEach(Self.trimPresets, id: \.0) { p in
                    Button(p.1) { ed.layer.trim = p.0; commit() }
                  }
                } label: {
                  HStack {
                    Text(Self.trimPresets.first(where: { $0.0 == ed.layer.trim })?.1 ?? "Custom").lineLimit(1)
                    Spacer(); Image(systemName: "chevron.up.chevron.down").font(.caption)
                  }
                  .padding(8).frame(maxWidth: .infinity)
                  .background(RoundedRectangle(cornerRadius: 8).fill(Color(.secondarySystemBackground)))
                }
              }
              .disabled(clay.fromOutline).opacity(clay.fromOutline ? 0.45 : 1)
              NumberField(label: "Extra clay", unit: "%", value: ed.layer.trim, decimals: 0) { v in guard v >= 0 else { return }; ed.layer.trim = v; commit() }
                .disabled(clay.fromOutline).opacity(clay.fromOutline ? 0.45 : 1)
            }
          }
          if clay.fromOutline {
            VStack(alignment: .leading, spacing: 6) {
              (Text("\(Format.weight(clay.trimmed, wUnit)) trimmed away").foregroundStyle(Color.clay).fontWeight(.semibold)
                + Text(", measured from the trim outline you drew, so the percentage is switched off."))
                .font(.footnote)
              Button("Switch the trim outline off") { ed.layer.removeTrimOutline(); ed.select(.wall, -1); commit() }
                .font(.footnote)
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(.secondarySystemBackground)))
          }
          Text("Shrinkage is total linear shrinkage, wet to fired, applied the same way to every dimension. Raw clay weight is the thrown (wet) clay volume times the density, plus the trimming allowance. For an exact figure, use the trim tool on the drawing to outline the clay as thrown; the trimmings are then measured from it instead. The presets cover clay trimmed away from thick bottoms and foot rings, and for teapots the lid and spout. Handles aren’t included.")
            .font(.caption).foregroundStyle(.secondary)
        }
      }
      .padding()
    }
    .scrollDismissesKeyboard(.interactively)
    .alert("Rename layer", isPresented: Binding(get: { renamingLayer != nil }, set: { if !$0 { renamingLayer = nil } })) {
      TextField("Layer name", text: $layerName)
      Button("Cancel", role: .cancel) { renamingLayer = nil }
      Button("Rename") {
        if let i = renamingLayer, ed.design.layers.indices.contains(i) {
          ed.design.layers[i].name = layerName.trimmingCharacters(in: .whitespacesAndNewlines)
          commit()
        }
        renamingLayer = nil
      }
    }
    .confirmationDialog(
      "Delete “\(deletingLayer.map { ed.design.layers.indices.contains($0) ? ed.design.layers[$0].displayName($0) : "" } ?? "")”?",
      isPresented: Binding(get: { deletingLayer != nil }, set: { if !$0 { deletingLayer = nil } }),
      titleVisibility: .visible
    ) {
      Button("Delete layer", role: .destructive) {
        if let i = deletingLayer { ed.removeLayer(i); commit() }
        deletingLayer = nil
      }
    } message: { Text("The other layers stay.") }
  }

  /// The design's layers, each a pot of its own in the same drawing. Tap a layer to edit it;
  /// tap the selected one for rename, hide and delete. The plus adds another pot.
  private var layersBar: some View {
    let totals = ed.design.totals()
    let many = ed.design.layers.count > 1
    return VStack(alignment: .leading, spacing: 6) {
      ScrollViewReader { proxy in ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          ForEach(Array(ed.design.layers.enumerated()), id: \.offset) { i, l in
            let chip = layerChip(i, l, clay: totals.layers[i].clay)
            let on = i == ed.active, color = LayerColors.color(i)
            HStack(spacing: 0) {
              Group {
                if on {
                  Menu { layerActions(i, l) } label: { chip }
                } else {
                  Button { ed.setActive(i) } label: { chip }
                }
              }
              .buttonStyle(.plain)
              // the layer's orientation: tap to turn it upside down (as thrown) or right side up
              Button { ed.toggleUpsideDown(i); commit() } label: {
                OrientationIcon(upsideDown: l.upsideDown)
                  .stroke(l.upsideDown ? color : Color.secondary, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                  .frame(width: 18, height: 18)
                  .padding(.leading, 6).padding(.trailing, 12).padding(.vertical, 7)
                  .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .accessibilityLabel("\(l.displayName(i)) upside down")
              .accessibilityValue(l.upsideDown ? "On" : "Off")
              .accessibilityAddTraits(.isToggle)
            }
            .background(Capsule().fill(on ? color.opacity(0.16) : Color(.secondarySystemBackground)))
            .overlay(Capsule().stroke(on ? color : .clear, lineWidth: 1.5))
            .opacity(l.hidden && !on ? 0.55 : 1)
            .contentShape(Capsule())
            .contextMenu { layerActions(i, l) }
            .id(i)
          }
          Button { ed.addLayer(); commit() } label: {
            Label("Add layer", systemImage: "plus").font(.subheadline)
              .padding(.horizontal, 12).padding(.vertical, 7)
              .overlay(Capsule().stroke(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
              .contentShape(Capsule())
          }
          .buttonStyle(.plain)
          .disabled(!ed.canAddLayer).opacity(ed.canAddLayer ? 1 : 0.4)
        }
        .padding(.vertical, 2)
      }
      // keep the selected layer in view
      .onAppear { proxy.scrollTo(ed.active, anchor: .center) }
      .onChange(of: ed.active) { withAnimation { proxy.scrollTo(ed.active, anchor: .center) } }
      }
      if many {
        (Text("All \(ed.design.layers.count) layers: ") + Text(Format.weight(totals.clay, wUnit)).fontWeight(.semibold)
          + Text(" raw clay · \(Format.volume(totals.capacity, volUnit)) capacity"))
          .font(.caption).foregroundStyle(.secondary).monospacedDigit()
      }
    }
  }

  private func layerChip(_ i: Int, _ l: PotLayer, clay: Double) -> some View {
    let on = i == ed.active, color = LayerColors.color(i)
    return HStack(spacing: 6) {
      Image(systemName: l.hidden ? "eye.slash" : "circle.fill")
        .font(.system(size: l.hidden ? 11 : 9)).foregroundStyle(color)
      Text(l.displayName(i)).font(.subheadline.weight(on ? .semibold : .regular)).lineLimit(1)
      Text(Format.weight(clay, wUnit)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
      if on { Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary) }
    }
    .padding(.leading, 12).padding(.vertical, 7)
    .contentShape(Rectangle())
    .accessibilityLabel("\(l.displayName(i))\(l.hidden ? ", hidden" : "")\(on ? ", selected" : "")")
  }

  @ViewBuilder private func layerActions(_ i: Int, _ l: PotLayer) -> some View {
    Button { layerName = l.name; renamingLayer = i } label: { Label("Rename", systemImage: "pencil") }
    Button { ed.toggleHidden(i); commit() } label: {
      Label(l.hidden ? "Show" : "Hide", systemImage: l.hidden ? "eye" : "eye.slash")
    }
    Button { ed.toggleUpsideDown(i); commit() } label: {
      Label(l.upsideDown ? "Turn right side up" : "Turn upside down", systemImage: "arrow.up.arrow.down")
    }
    if ed.design.layers.count > 1 {
      Button(role: .destructive) { deletingLayer = i } label: { Label("Delete layer", systemImage: "trash") }
    }
  }

  /// Drawing tools float on the canvas, like a tool palette in a drawing app.
  private var toolPalette: some View {
    let line = ed.selLine, a = ed.selAnchors
    let n = a.count, i = ed.selected
    let hasSel = i >= 0 && i < n, isEnd = i == 0 || i == n - 1
    let mode: PointMode? = hasSel ? (isEnd && ed.layer.pointMode(i, line: line) == .sharp ? .smooth : ed.layer.pointMode(i, line: line)) : nil
    let hasTrim = ed.showTrim
    func tool(_ icon: String, _ label: String, on: Bool = false, enabled: Bool = true, role: ButtonRole? = nil, _ act: @escaping () -> Void) -> some View {
      Button(role: role, action: act) {
        Image(systemName: icon).font(.system(size: 16, weight: .medium))
          .frame(width: 36, height: 36)
          .background(RoundedRectangle(cornerRadius: 8).fill(on ? Color.accentColor.opacity(0.18) : .clear))
          .foregroundStyle(on ? Color.accentColor : role == .destructive ? Color.red : Color.primary)
      }
      .buttonStyle(.plain)
      .disabled(!enabled).opacity(enabled ? 1 : 0.35)
      .accessibilityLabel(label)
    }
    return HStack(spacing: 2) {
      tool("plus", "Add point", enabled: ed.layer.canAddPoint(line)) {
        if let j = ed.layer.addPointInBiggestGap(line: line) { ed.select(line, j); commit() }
      }
      tool("minus", "Remove point", enabled: hasSel && !isEnd, role: .destructive) {
        ed.layer.removePoint(i, line: line); ed.select(.wall, -1); commit()
      }
      Divider().frame(height: 26).padding(.horizontal, 3)
      tool("point.topleft.down.to.point.bottomright.curvepath", isEnd ? "Curved" : "Smooth", on: mode == .smooth, enabled: hasSel) {
        ed.layer.setPointMode(i, .smooth, line: line); commit()
      }
      tool("chevron.up", "Sharp", on: mode == .sharp, enabled: hasSel && !isEnd) {
        ed.layer.setPointMode(i, .sharp, line: line); commit()
      }
      tool("line.diagonal", "Straight", on: mode == .straight, enabled: hasSel) {
        ed.layer.setPointMode(i, .straight, line: line); commit()
      }
      Divider().frame(height: 26).padding(.horizontal, 3)
      tool("square.bottomhalf.filled", hasTrim ? "Switch trim outline off" : ed.fired ? "Trim outline, in the Thrown view" : "Draw trim outline", on: hasTrim) {
        // in the Fired view, Trim first switches to Thrown, where the outline is drawn
        if ed.fired {
          ed.fired = false; viewMode = "thrown"
          if ed.layer.hasTrimOutline { return }
        } else if hasTrim { ed.layer.removeTrimOutline(); ed.select(.wall, -1); commit(); return }
        ed.layer.addTrimOutline(); ed.select(.trim, 1)
        commit()
      }
      let count = line == .trim ? n : n - 2, maxCount = line == .trim ? PotLayer.maxTrimPoints : PotLayer.maxWallPoints
      Text("\(line == .trim ? "trim " : "")\(count)/\(maxCount)").font(.caption2).monospacedDigit().foregroundStyle(.secondary)
        .padding(.horizontal, 6).accessibilityLabel("\(count) of \(maxCount) \(line == .trim ? "trim outline" : "wall") points")
    }
    .padding(4)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08)))
    .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
  }

  @ViewBuilder private var pointInfo: some View {
    let a = ed.selAnchors, n = a.count
    if ed.selected >= 0 && ed.selected < n {
      let i = ed.selected, p = a[i]
      let name = ed.selLine == .trim
        ? (i == 0 ? "Trim outline start" : i == n - 1 ? "Trim outline meets the wall" : "Trim point \(i)")
        : (i == 0 ? "Base" : i == n - 1 ? "Rim" : "Point \(i)")
      // height above the base line, as drawn
      let above = ed.layer.lift + (ed.layer.upsideDown ? ed.results.H - p.y : p.y)
      Text("\(name): radius \(Format.fx(p.x * ed.k)) · height \(Format.fx(above * ed.k)) cm")
        .font(.caption).monospacedDigit()
    } else {
      Text("Tap a point to select it, then drag it or its handles anywhere, even to the centre line to close the form. Double-tap the wall to add a point. The trim tool draws the clay as thrown, before trimming, in the Thrown view.")
        .font(.caption).foregroundStyle(.secondary)
    }
  }

  /// Fired and thrown sizes side by side, shown in a popover from the drawing.
  private func sizesTable(_ r: Results, _ kT: Double) -> some View {
    VStack(spacing: 6) {
      HStack {
        Text("outside ") + Text("/ inside").foregroundStyle(Color.water)
        Spacer()
        Text("Fired").lineLimit(1).frame(width: 116, alignment: .trailing).fontWeight(ed.fired ? .semibold : .regular)
        Text("Thrown").lineLimit(1).frame(width: 116, alignment: .trailing).fontWeight(ed.fired ? .regular : .semibold)
      }
      .font(.caption.smallCaps()).foregroundStyle(.secondary)
      Divider()
      let rim = ed.layer.pts.last!, base = ed.layer.pts[0]
      tableRow("Height / depth", r.H, r.depth, r.ok, kT)
      tableRow("Rim Ø", rim.x * 2, r.inRimR * 2, r.ok, kT)
      tableRow("Widest Ø", r.maxR * 2, r.inMaxR * 2, r.ok, kT)
      tableRow("Base / floor Ø", base.x * 2, r.inFloorR * 2, r.ok, kT)
      Divider()
      simpleRow("Wall", "\(Format.fx(ed.layer.wall * 10)) mm", "\(Format.fx(ed.layer.wall * 10 * kT)) mm")
      simpleRow("Floor", "\(Format.fx(ed.layer.floor * 10)) mm", "\(Format.fx(ed.layer.floor * 10 * kT)) mm")
      simpleRow("Capacity", Format.volume(r.brimVol, volUnit), Format.volume(r.brimVol * pow(kT, 3), volUnit))
    }
    .font(.subheadline).monospacedDigit()
    .padding(16)
    .frame(width: 380)
  }

  private func tile(_ label: String, _ value: String, _ sub: String) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(label).font(.caption).foregroundStyle(.secondary)
      Text(value).font(.title3.weight(.semibold)).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
      Text(sub).font(.caption2).foregroundStyle(.secondary).monospacedDigit().minimumScaleFactor(0.8).lineLimit(1)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
  }

  private func tableRow(_ name: String, _ outside: Double, _ inside: Double, _ ok: Bool, _ kT: Double) -> some View {
    func cell(_ k: Double) -> Text {
      Text(Format.fx(outside * k)) + Text(" / \(ok ? Format.fx(inside * k) : "–")").foregroundStyle(Color.water) + Text(" cm").foregroundStyle(.secondary)
    }
    return HStack {
      Text(name).foregroundStyle(.secondary)
      Spacer()
      cell(1).lineLimit(1).frame(width: 116, alignment: .trailing).fontWeight(ed.fired ? .semibold : .regular)
      cell(kT).lineLimit(1).frame(width: 116, alignment: .trailing).fontWeight(ed.fired ? .regular : .semibold)
    }
  }

  private func simpleRow(_ name: String, _ fired: String, _ thrown: String) -> some View {
    HStack {
      Text(name).foregroundStyle(.secondary)
      Spacer()
      Text(fired).lineLimit(1).frame(width: 116, alignment: .trailing).fontWeight(ed.fired ? .semibold : .regular)
      Text(thrown).lineLimit(1).frame(width: 116, alignment: .trailing).fontWeight(ed.fired ? .regular : .semibold)
    }
  }

  private func section<C: View>(_ title: String, badge: String? = nil, @ViewBuilder _ content: () -> C) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 6) {
        Text(title.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        if let badge { Text(badge).font(.caption).foregroundStyle(Color.clay) }
      }
      content()
    }
  }
}

/// A number input that shows a value and reports edits as you type, like the website.
struct NumberField: View {
  let label: String
  let unit: String
  let value: Double
  var decimals = 1
  var inside = false
  let onChange: (Double) -> Void

  @State private var text = ""
  @FocusState private var focused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      (Text(label + " ") + Text(unit).foregroundStyle(.tertiary)).font(.caption).foregroundStyle(.secondary)
      TextField(label, text: $text)
        .keyboardType(.decimalPad)
        .focused($focused)
        .monospacedDigit()
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(.secondarySystemBackground)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(inside ? Color.water.opacity(0.45) : .clear))
        .onChange(of: text) {
          guard focused, let v = Double(text.replacingOccurrences(of: ",", with: ".")), v.isFinite else { return }
          onChange(v)
        }
    }
    .frame(maxWidth: .infinity)
    .onAppear { text = Format.fx(value, decimals) }
    .onChange(of: value) { if !focused { text = Format.fx(value, decimals) } }
    .onChange(of: focused) { if !focused { text = Format.fx(value, decimals) } }
  }
}

/// Shares the design as a .pot.json file the website can open.
struct PotExport: Transferable {
  let design: Design

  var filename: String {
    let cleaned = design.name.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || " -_".unicodeScalars.contains($0) }
    let base = String(String.UnicodeScalarView(cleaned)).trimmingCharacters(in: .whitespaces)
    return (base.isEmpty ? "pot" : base) + ".pot.json"
  }

  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(exportedContentType: .json) { e in
      let url = FileManager.default.temporaryDirectory.appendingPathComponent(e.filename)
      try PotFile(e.design).json().write(to: url, options: .atomic)
      return SentTransferredFile(url)
    }
  }
}
