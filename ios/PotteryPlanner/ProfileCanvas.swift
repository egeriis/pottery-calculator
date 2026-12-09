import PotteryKit
import SwiftUI

/// The pot's cross-section, with the fill line, the other state (thrown or fired) as a dashed
/// outline, dimensions, and draggable points and handles while editing.
struct ProfileCanvas: View {
  @Bindable var ed: EditorModel
  /// Called when a drag or tap edit is finished, to store the design.
  var onCommit: () -> Void

  @Environment(\.colorScheme) private var scheme
  @State private var dragFit: Fit?
  @State private var target: Target?
  @State private var lastTap: (time: Date, at: CGPoint)?
  /// Pinch zoom on top of the fitted view: scale, and how far the view is moved (points).
  @State private var zoom: Double = Screenshots.scene == "zoom" ? 2.2 : 1
  @State private var offset: CGSize = Screenshots.scene == "zoom" ? CGSize(width: -150, height: 140) : .zero
  @State private var pinchStart: (zoom: Double, offset: CGSize)?
  @State private var panStart: CGSize?
  static let maxZoom = 8.0

  init(ed: EditorModel, onCommit: @escaping () -> Void) {
    _ed = Bindable(ed)
    self.onCommit = onCommit
  }

  /// flipH: the height an upside-down layer turns over in, held still while dragging.
  struct Fit: Equatable { var s: Double; var cx: Double; var baseY: Double; var flipH: Double = 0; var lo: Double = 0 }
  enum Target: Equatable { case anchor(PotLayer.Line, Int), handle(PotLayer.Line, Int, PotLayer.Side) }

  var body: some View {
    GeometryReader { geo in
      let r = ed.results, others = ed.others
      let base = dragFit ?? Self.fit(ed.layer, r, others: others.map { ($0.r, $0.layer.lift) }, kT: ed.kThrown, size: geo.size, editing: ed.editing)
      let fit = zoomed(base)
      Canvas { ctx, size in draw(&ctx, size: size, r: r, others: others, fit: fit) }
        .contentShape(Rectangle())
        // while zoomed in, a drag on empty canvas moves the view, so the drag gesture is on then too
        .gesture(drag(fit, base: base), including: ed.editing || zoom > 1 ? .all : .none)
        .simultaneousGesture(pinch(base))
        // tap another layer to select it (while editing, the drag gesture handles taps)
        .simultaneousGesture(SpatialTapGesture().onEnded { v in _ = pickLayer(at: v.location, fit) }, including: ed.editing ? .none : .all)
    }
    .clipped()
    .overlay(alignment: .bottomTrailing) {
      if zoom > 1.01 {
        Button {
          withAnimation(.snappy) { zoom = 1; offset = .zero }
        } label: {
          Label("\(Format.fx(zoom, 1))×", systemImage: "arrow.down.right.and.arrow.up.left")
            .font(.caption.weight(.medium)).monospacedDigit()
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(.regularMaterial, in: Capsule())
        }
        .buttonStyle(.plain)
        .padding(12)
        .accessibilityLabel("Zoom out to fit")
      }
    }
    .accessibilityElement()
    .accessibilityLabel("Pot cross-section")
    .accessibilityValue("Height \(Format.fx(ed.results.H * ed.k)) centimetres, rim \(Format.fx(ed.layer.pts.last!.x * 2 * ed.k)) centimetres across")
  }

  static func fit(_ d: PotLayer, _ r: Results, others: [(r: Results, lift: Double)] = [], kT: Double, size: CGSize, editing: Bool = false) -> Fit {
    var R = r.maxR, Ht = r.H
    for p in d.pts + d.anchors(.trim) {
      for h in [p.hin, p.hout] { R = max(R, p.x, p.x + h.dx); Ht = max(Ht, p.y + h.dy) }
    }
    // every shown layer counts the same: from the lowest base to the highest top
    var lo = d.lift
    Ht += d.lift
    for o in others { R = max(R, o.r.maxR); Ht = max(Ht, o.lift + o.r.H); lo = min(lo, o.lift) }
    R *= kT; Ht *= kT; lo *= kT
    // room for the depth label at the side, and for the tools palette along the top while editing
    let padX = 62.0, padT = editing ? 72.0 : 40.0, padB = 40.0
    let w = Double(size.width), h = Double(size.height)
    let s = max(1, min((w - 2 * padX) / (2 * max(R, 0.1)), (h - padT - padB) / max(Ht - lo, 0.1)))
    return Fit(s: s, cx: w / 2, baseY: padT + Ht * s + (h - padT - padB - (Ht - lo) * s) / 2, flipH: r.H, lo: lo)
  }

  // MARK: Drawing

  private var ink: Color { scheme == .dark ? Color(white: 0.93) : Color(red: 0.17, green: 0.14, blue: 0.13) }
  private var muted: Color { .secondary }
  private var grid: Color { scheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.05) }
  private var gridStrong: Color { scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.09) }

  private func draw(_ ctx: inout GraphicsContext, size: CGSize, r: Results, others: [(i: Int, layer: PotLayer, r: Results)], fit: Fit) {
    let kp = ed.k, kg = ed.kGhost, kT = ed.kThrown
    // the selected layer is drawn in its own colour; the first layer's is the clay colour
    let clay = LayerColors.color(ed.active)
    let clayFill = ed.active == 0 ? Color.clayFill.opacity(scheme == .dark ? 0.55 : 1) : clay.opacity(scheme == .dark ? 0.34 : 0.3)
    let X = { (x: Double) in CGFloat(fit.cx + x * fit.s) }
    let Y = { (y: Double) in CGFloat(fit.baseY - y * fit.s) }
    // heights of the selected layer: model y shown at scale k, turned over if it's upside down
    // lift: how far the layer stands above the base line, in the shown state, so the other
    // state's outline stays on the layer's own base
    let flip = ed.layer.upsideDown, lift = ed.layer.lift
    let YY = { (y: Double, k: Double) in CGFloat(fit.baseY - (lift * kp + (flip ? fit.flipH - y : y) * k) * fit.s) }
    let w = Double(size.width), h = Double(size.height)

    // 1 cm grid in the displayed scale
    var c = Int((-fit.cx / fit.s).rounded(.down))
    while Double(c) <= ((w - fit.cx) / fit.s).rounded(.up) {
      var p = Path(); p.move(to: CGPoint(x: X(Double(c)), y: 0)); p.addLine(to: CGPoint(x: X(Double(c)), y: h))
      ctx.stroke(p, with: .color(c % 5 == 0 ? gridStrong : grid), lineWidth: 1)
      c += 1
    }
    c = Int(((fit.baseY - h) / fit.s).rounded(.down))
    while Double(c) <= (fit.baseY / fit.s).rounded(.up) {
      var p = Path(); p.move(to: CGPoint(x: 0, y: Y(Double(c)))); p.addLine(to: CGPoint(x: w, y: Y(Double(c))))
      ctx.stroke(p, with: .color(c % 5 == 0 ? gridStrong : grid), lineWidth: 1)
      c += 1
    }

    // A section's outline only where it meets the outside: a profile that folds back (a rim
    // turned in for a lid gallery) has wall bands that overlap, whose inner edges would
    // otherwise draw lines across the clay.
    func outline(_ path: Path, _ color: Color, _ width: CGFloat) {
      ctx.drawLayer { l in
        l.clip(to: path, options: .inverse)
        l.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width * 2, lineJoin: .round))
      }
    }

    func mirrored(_ chain: [P], _ k: Double, _ yf: ((Double, Double) -> CGFloat)? = nil) -> Path {
      let yf = yf ?? YY
      var p = Path()
      guard let first = chain.first else { return p }
      p.move(to: CGPoint(x: X(first.x * k), y: yf(first.y, k)))
      for q in chain.dropFirst() { p.addLine(to: CGPoint(x: X(q.x * k), y: yf(q.y, k))) }
      for q in chain.reversed() { p.addLine(to: CGPoint(x: X(-q.x * k), y: yf(q.y, k))) }
      p.closeSubpath()
      return p
    }

    // water to the fill line, under the other layers so they show through it
    // (not drawn upside down, where it would hang from the floor)
    if r.ok && !flip && r.cavFill.count > 1 && r.fillLevel > ed.layer.floor {
      ctx.fill(mirrored(r.cavFill, kp), with: .color(Color.water.opacity(0.22)))
      let top = (x: r.fillLineR, y: r.fillLevel)
      var line = Path()
      line.move(to: CGPoint(x: X(-top.x * kp), y: YY(top.y, kp))); line.addLine(to: CGPoint(x: X(top.x * kp), y: YY(top.y, kp)))
      ctx.stroke(line, with: .color(.water), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
      ctx.draw(Text("fill line").font(.caption2).foregroundStyle(Color.water),
               at: CGPoint(x: X(-top.x * kp) + 6, y: YY(top.y, kp) + 10), anchor: .leading)
    }

    // other layers: a light section in their colour, named at the rim
    for o in others {
      let color = LayerColors.color(o.i)
      let oFlip = o.layer.upsideDown, oH = o.r.H, oLift = o.layer.lift
      let oY = { (y: Double, k: Double) in CGFloat(fit.baseY - (oLift + (oFlip ? oH - y : y)) * k * fit.s) }
      let path = mirrored(o.r.ok ? o.r.clayChain : o.r.outer, kp, oY)
      ctx.fill(path, with: .color(color.opacity(0.13)))
      outline(path, color.opacity(0.85), 1.4)
      let rim = o.layer.pts[o.layer.pts.count - 1]
      ctx.draw(Text(o.layer.displayName(o.i)).font(.caption2.weight(.medium)).foregroundStyle(color),
               at: CGPoint(x: X(max(rim.x, 0.3) * kp) + 5, y: oY(rim.y, kp) - 8), anchor: .leading)
    }

    // clay section
    if r.ok {
      let path = mirrored(r.clayChain, kp)
      ctx.fill(path, with: .color(clayFill))
      outline(path, clay, 1.6)
    } else {
      let path = mirrored(r.outer, kp)
      ctx.fill(path, with: .color(clayFill.opacity(0.6)))
      outline(path, .red, 1.6)
    }

    // trim outline (Thrown view only): the clay before trimming, as a grey dashed line like the
    // other state's outline, hatched where it's trimmed away
    if !r.trimLoop.isEmpty && ed.showTrim {
      let tp = Geometry.sampleOuter(ed.layer.trimPts, per: 24)
      for sgn in [1.0, -1.0] {
        var region = Path()
        region.move(to: CGPoint(x: X(sgn * r.trimLoop[0].x * kp), y: YY(r.trimLoop[0].y, kp)))
        for q in r.trimLoop.dropFirst() { region.addLine(to: CGPoint(x: X(sgn * q.x * kp), y: YY(q.y, kp))) }
        region.closeSubpath()
        let box = region.boundingRect
        ctx.drawLayer { layer in
          layer.clip(to: region)
          var hatch = Path()
          var x = box.minX - box.height
          while x < box.maxX {
            hatch.move(to: CGPoint(x: x, y: box.maxY)); hatch.addLine(to: CGPoint(x: x + box.height, y: box.minY))
            x += 6
          }
          layer.stroke(hatch, with: .color(.gray.opacity(0.75)), lineWidth: 1)
        }
        var outline = Path()
        outline.move(to: CGPoint(x: X(sgn * tp[0].x * kp), y: YY(tp[0].y, kp)))
        for q in tp.dropFirst() { outline.addLine(to: CGPoint(x: X(sgn * q.x * kp), y: YY(q.y, kp))) }
        ctx.stroke(outline, with: .color(.gray), style: StrokeStyle(lineWidth: 1.3, dash: [6, 5]))
      }
    }

    // ghost outline: left wall down, across the base, right wall up
    var ghost = Path()
    let rev = Array(r.outer.reversed())
    if let f = rev.first {
      ghost.move(to: CGPoint(x: X(-f.x * kg), y: YY(f.y, kg)))
      for q in rev.dropFirst() { ghost.addLine(to: CGPoint(x: X(-q.x * kg), y: YY(q.y, kg))) }
      for q in r.outer { ghost.addLine(to: CGPoint(x: X(q.x * kg), y: YY(q.y, kg))) }
    }
    ctx.stroke(ghost, with: .color(.gray), style: StrokeStyle(lineWidth: 1.3, dash: [6, 5]))

    // centre axis
    var axis = Path()
    axis.move(to: CGPoint(x: fit.cx, y: Double(Y((lift + max(r.H, fit.flipH)) * kT)) - 20)); axis.addLine(to: CGPoint(x: fit.cx, y: Double(Y(min(0, lift * kT, fit.lo))) + 10))
    ctx.stroke(axis, with: .color(.gray.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [10, 4, 2, 4]))

    // dimensions in the displayed state: outside, then inside in blue
    let pts = ed.layer.pts
    let rim = pts[pts.count - 1], base = pts[0]
    let rimIn = r.ok && !r.closed ? "in \(Format.fx(r.inRimR * 2 * kp))" : nil
    let floorIn = r.ok ? "floor in \(Format.fx(r.inFloorR * 2 * kp))" : nil
    let rimOnTop = rim.y >= r.H - 1e-6
    if !flip {
      let topY = min(Double(YY(r.H, kp)), Double(YY(r.H, kg)), pts.map { Double(YY($0.y + max(0, $0.hin.dy), kp)) }.min() ?? 0)
      // the rim may sit below the shoulder, or close at the axis (then there is nothing to measure)
      if rim.x > 0.02 {
        let y = rimOnTop ? CGFloat(min(topY, Double(YY(r.H, kp)))) - 14 : YY(rim.y, kp) - 10
        hDim(&ctx, X(-rim.x * kp), X(rim.x * kp), y, "Ø \(Format.fx(rim.x * 2 * kp))", rimIn, below: false)
      }
      hDim(&ctx, X(-base.x * kp), X(base.x * kp), YY(0, kp) + 16, "Ø \(Format.fx(base.x * 2 * kp))", floorIn, below: true)
    } else {
      // upside down: the rim is at the bottom and the base on top
      if rim.x > 0.02 {
        let y = rimOnTop ? max(YY(rim.y, kp), YY(rim.y, kg)) + 16 : YY(rim.y, kp) + 16
        hDim(&ctx, X(-rim.x * kp), X(rim.x * kp), y, "Ø \(Format.fx(rim.x * 2 * kp))", rimIn, below: true)
      }
      hDim(&ctx, X(-base.x * kp), X(base.x * kp), min(YY(0, kp), YY(0, kg)) - 14, "Ø \(Format.fx(base.x * 2 * kp))", floorIn, below: false)
    }
    if r.maxR - max(rim.x, base.x) > 0.02 {
      hDim(&ctx, X(-r.maxR * kp), X(r.maxR * kp), YY(r.maxY, kp),
           "Ø \(Format.fx(r.maxR * 2 * kp))", r.ok ? "in \(Format.fx(r.inMaxR * 2 * kp))" : nil, below: false)
    }
    vDim(&ctx, X(r.maxR * kT) + 18, YY(0, kp), YY(r.H, kp), Format.fx(r.H * kp), color: ink, leading: true)
    if r.ok {
      vDim(&ctx, X(-r.maxR * kT) - 18, YY(ed.layer.floor, kp), YY(r.brim, kp), "depth\n\(Format.fx(r.depth * kp))", color: .water, leading: false)
    }

    // handles and anchors, trim outline first so the wall's points sit on top
    guard ed.editing else { return }
    for line in [PotLayer.Line.trim, .wall] {
      let lp = ed.shown(line), lineInk: Color = line == .trim ? .gray : ink
      for (i, p) in lp.enumerated() {
        let sel = line == ed.selLine && i == ed.selected
        for side in [PotLayer.Side.hin, .hout] {
          if (i == 0 && side == .hin) || (i == lp.count - 1 && side == .hout) { continue }
          let hd = side == .hin ? p.hin : p.hout
          if hd.length < 1e-6 { continue }
          let a = CGPoint(x: X(p.x * kp), y: YY(p.y, kp)), hp = CGPoint(x: X((p.x + hd.dx) * kp), y: YY((p.y + hd.dy), kp))
          var l = Path(); l.move(to: a); l.addLine(to: hp)
          ctx.stroke(l, with: .color(clay.opacity(sel ? 1 : 0.4)), lineWidth: 1)
          let dot = Path(ellipseIn: CGRect(x: hp.x - 5, y: hp.y - 5, width: 10, height: 10))
          ctx.fill(dot, with: .color(Color(.systemBackground)))
          ctx.stroke(dot, with: .color(clay.opacity(sel ? 1 : 0.55)), lineWidth: 1.5)
        }
      }
      for (i, p) in lp.enumerated() {
        let end = i == 0 || i == lp.count - 1, sel = line == ed.selLine && i == ed.selected
        let a = CGPoint(x: X(p.x * kp), y: YY(p.y, kp)), rr: CGFloat = (sel ? 9 : 7.5) * (line == .trim ? 0.85 : 1)
        let shape: Path
        if ed.layer.pointMode(i, line: line) == .smooth {
          shape = Path(ellipseIn: CGRect(x: a.x - rr, y: a.y - rr, width: rr * 2, height: rr * 2))
        } else {
          var d = Path()
          d.move(to: CGPoint(x: a.x, y: a.y - rr * 1.1)); d.addLine(to: CGPoint(x: a.x + rr * 1.1, y: a.y))
          d.addLine(to: CGPoint(x: a.x, y: a.y + rr * 1.1)); d.addLine(to: CGPoint(x: a.x - rr * 1.1, y: a.y)); d.closeSubpath()
          shape = d
        }
        ctx.fill(shape, with: .color(end ? Color(.systemBackground) : lineInk))
        ctx.stroke(shape, with: .color(sel ? (line == .trim ? ink : clay) : lineInk), lineWidth: end || sel ? 2.5 : 1.5)
      }
    }
  }

  private func hDim(_ ctx: inout GraphicsContext, _ x1: CGFloat, _ x2: CGFloat, _ y: CGFloat, _ text: String, _ inText: String?, below: Bool) {
    var p = Path()
    p.move(to: CGPoint(x: x1, y: y)); p.addLine(to: CGPoint(x: x2, y: y))
    p.move(to: CGPoint(x: x1, y: y - 4)); p.addLine(to: CGPoint(x: x1, y: y + 4))
    p.move(to: CGPoint(x: x2, y: y - 4)); p.addLine(to: CGPoint(x: x2, y: y + 4))
    ctx.stroke(p, with: .color(.gray), lineWidth: 1)
    var t = Text(text).foregroundStyle(ink)
    if let inText { t = t + Text("  " + inText).foregroundStyle(Color.water) }
    ctx.draw(t.font(.caption2).monospacedDigit(), at: CGPoint(x: (x1 + x2) / 2, y: below ? y + 11 : y - 9))
  }

  private func vDim(_ ctx: inout GraphicsContext, _ x: CGFloat, _ y1: CGFloat, _ y2: CGFloat, _ text: String, color: Color, leading: Bool) {
    var p = Path()
    p.move(to: CGPoint(x: x, y: y1)); p.addLine(to: CGPoint(x: x, y: y2))
    p.move(to: CGPoint(x: x - 4, y: y1)); p.addLine(to: CGPoint(x: x + 4, y: y1))
    p.move(to: CGPoint(x: x - 4, y: y2)); p.addLine(to: CGPoint(x: x + 4, y: y2))
    ctx.stroke(p, with: .color(color == ink ? .gray : color), lineWidth: 1)
    ctx.draw(Text(text).font(.caption2).monospacedDigit().foregroundStyle(color),
             at: CGPoint(x: leading ? x + 5 : x - 5, y: (y1 + y2) / 2), anchor: leading ? .leading : .trailing)
  }

  // MARK: Zoom

  /// The fitted view with the pinch zoom and pan applied.
  private func zoomed(_ f: Fit) -> Fit {
    Fit(s: f.s * zoom, cx: f.cx + Double(offset.width), baseY: f.baseY + Double(offset.height), flipH: f.flipH, lo: f.lo)
  }

  /// Pinch to zoom, keeping the spot between your fingers in place. Back to 1× resets the view.
  private func pinch(_ base: Fit) -> some Gesture {
    MagnifyGesture()
      .onChanged { v in
        if pinchStart == nil { pinchStart = (zoom, offset) }
        guard let start = pinchStart else { return }
        let z = min(Self.maxZoom, max(1, start.zoom * Double(v.magnification)))
        // the model point under the pinch stays under it
        let a = v.startLocation, k = z / start.zoom
        let cx0 = base.cx + Double(start.offset.width), by0 = base.baseY + Double(start.offset.height)
        let cx1 = Double(a.x) - (Double(a.x) - cx0) * k, by1 = Double(a.y) + (by0 - Double(a.y)) * k
        zoom = z
        offset = z <= 1.001 ? .zero : CGSize(width: cx1 - base.cx, height: by1 - base.baseY)
      }
      .onEnded { _ in pinchStart = nil }
  }

  // MARK: Touch

  /// Selects the other layer under a tap: the smallest one whose outline holds the point,
  /// unless the point is inside the selected layer and that one is smaller. Returns true if it switched.
  @discardableResult
  private func pickLayer(at pt: CGPoint, _ fit: Fit) -> Bool {
    let kp = ed.k
    func silhouette(_ r: Results, upsideDown: Bool, flipH: Double, lift: Double) -> Path {
      var p = Path()
      guard let first = r.outer.first else { return p }
      let X = { (x: Double) in CGFloat(fit.cx + x * kp * fit.s) }
      let Y = { (y: Double) in CGFloat(fit.baseY - (lift + (upsideDown ? flipH - y : y)) * kp * fit.s) }
      p.move(to: CGPoint(x: X(first.x), y: Y(first.y)))
      for q in r.outer.dropFirst() { p.addLine(to: CGPoint(x: X(q.x), y: Y(q.y))) }
      for q in r.outer.reversed() { p.addLine(to: CGPoint(x: X(-q.x), y: Y(q.y))) }
      p.closeSubpath()
      return p
    }
    let size = { (r: Results) in r.maxR * r.H }
    let hits = ed.others.filter { silhouette($0.r, upsideDown: $0.layer.upsideDown, flipH: $0.r.H, lift: $0.layer.lift).contains(pt) }.min { size($0.r) < size($1.r) }
    guard let hit = hits else { return false }
    let own = ed.results
    if silhouette(own, upsideDown: ed.layer.upsideDown, flipH: fit.flipH, lift: ed.layer.lift).contains(pt) && size(own) <= size(hit.r) { return false }
    ed.setActive(hit.i)
    return true
  }

  /// x and y in the layer's own profile; v: height above the base line (fired cm).
  private func toModel(_ pt: CGPoint, _ fit: Fit) -> (x: Double, y: Double, v: Double) {
    let snap = { (v: Double) in (v * 20).rounded() / 20 } // 0.5 mm in the displayed scale
    let v = snap((fit.baseY - Double(pt.y)) / fit.s) / ed.k, h = v - ed.layer.lift
    return (snap((Double(pt.x) - fit.cx) / fit.s) / ed.k, ed.layer.upsideDown ? fit.flipH - h : h, v)
  }

  private func hitTest(_ pt: CGPoint, _ fit: Fit) -> Target? {
    let kp = ed.k
    let flip = ed.layer.upsideDown, lift = ed.layer.lift
    // takes model heights already scaled by kp, like the drawing
    let X = { (x: Double) in fit.cx + x * fit.s }, Y = { (y: Double) in fit.baseY - (lift * kp + (flip ? fit.flipH * kp - y : y)) * fit.s }
    var best: (Target, Double)?
    func consider(_ t: Target, _ x: Double, _ y: Double, _ radius: Double) {
      let d = hypot(Double(pt.x) - x, Double(pt.y) - y)
      if d <= radius && (best == nil || d < best!.1) { best = (t, d) }
    }
    for line in [PotLayer.Line.wall, .trim] {
      let pts = ed.shown(line)
      for (i, p) in pts.enumerated() {
        for side in [PotLayer.Side.hin, .hout] {
          if (i == 0 && side == .hin) || (i == pts.count - 1 && side == .hout) { continue }
          let hd = side == .hin ? p.hin : p.hout
          if hd.length < 1e-6 { continue }
          consider(.handle(line, i, side), X((p.x + hd.dx) * kp), Y((p.y + hd.dy) * kp), 18)
        }
      }
    }
    // anchors win when they overlap a handle
    if let b = best { best = (b.0, b.1 + 6) }
    for line in [PotLayer.Line.wall, .trim] {
      for (i, p) in ed.shown(line).enumerated() { consider(.anchor(line, i), X(p.x * kp), Y(p.y * kp), 24) }
    }
    return best?.0
  }

  private func drag(_ fit: Fit, base: Fit) -> some Gesture {
    DragGesture(minimumDistance: 0, coordinateSpace: .local)
      .onChanged { v in
        if dragFit == nil {
          dragFit = base
          panStart = offset
          target = ed.editing && pinchStart == nil ? hitTest(v.startLocation, fit) : nil
          switch target {
          case .anchor(let line, let i), .handle(let line, let i, _): ed.select(line, i)
          case nil: break
          }
          ed.dragging = target != nil
        }
        // pinching: leave the points alone
        if pinchStart != nil { return }
        guard let target else {
          // empty canvas: move the view while zoomed in
          if zoom > 1, let p = panStart {
            offset = CGSize(width: p.width + v.translation.width, height: p.height + v.translation.height)
          }
          return
        }
        guard hypot(v.translation.width, v.translation.height) > 2 else { return }
        let m = toModel(v.location, fit)
        switch target {
        case .anchor(let line, let i):
          // the base corner moves the whole layer up or down: its lift above the base line
          if line == .wall && i == 0 { ed.layer.setLift(ed.layer.upsideDown ? m.v - fit.flipH : m.v) }
          ed.layer.movePoint(i, x: m.x, y: m.y, line: line)
        case .handle(let line, let i, let side): ed.layer.moveHandle(i, side, x: m.x, y: m.y, line: line)
        }
        ed.layer.attachTrim()
      }
      .onEnded { v in
        let usedFit = fit
        let moved = hypot(v.translation.width, v.translation.height) > 6
        let hit = target
        dragFit = nil
        panStart = nil
        target = nil
        ed.dragging = false
        if moved { if hit != nil { onCommit() }; return }
        if !ed.editing || pinchStart != nil { return }
        // a tap: double tap toggles smooth/sharp on a point, or adds a point on the wall
        let now = Date()
        let isDouble = lastTap.map { now.timeIntervalSince($0.time) < 0.35 && hypot($0.at.x - v.location.x, $0.at.y - v.location.y) < 30 } ?? false
        if isDouble { lastTap = nil } else { lastTap = (time: now, at: v.location) }
        if isDouble {
          switch hit {
          case .anchor(let line, let i):
            if i > 0 && i < ed.shown(line).count - 1 {
              ed.layer.setPointMode(i, ed.layer.pointMode(i, line: line) == .smooth ? .sharp : .smooth, line: line)
              onCommit()
            }
          case .handle: break
          case nil:
            let m = toModel(v.location, usedFit), tol = 16 / (usedFit.s * ed.k)
            if ed.showTrim, let i = ed.layer.addTrimPoint(atX: abs(m.x), y: m.y, tolerance: tol) {
              ed.select(.trim, i)
              onCommit()
            } else if let i = ed.layer.addPoint(atX: abs(m.x), y: m.y, tolerance: tol) {
              ed.select(.wall, i)
              onCommit()
            }
          }
        } else if hit == nil {
          if !pickLayer(at: v.location, usedFit) { ed.select(.wall, -1) }
        }
      }
  }
}
