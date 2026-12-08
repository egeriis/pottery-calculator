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

  init(ed: EditorModel, onCommit: @escaping () -> Void) {
    _ed = Bindable(ed)
    self.onCommit = onCommit
  }

  struct Fit: Equatable { var s: Double; var cx: Double; var baseY: Double }
  enum Target: Equatable { case anchor(Design.Line, Int), handle(Design.Line, Int, Design.Side) }

  var body: some View {
    GeometryReader { geo in
      let r = ed.results
      let fit = dragFit ?? Self.fit(ed.design, r, kT: ed.kThrown, size: geo.size, editing: ed.editing)
      Canvas { ctx, size in draw(&ctx, size: size, r: r, fit: fit) }
        .contentShape(Rectangle())
        .gesture(drag(fit), including: ed.editing ? .all : .none)
    }
    .accessibilityElement()
    .accessibilityLabel("Pot cross-section")
    .accessibilityValue("Height \(Format.fx(ed.results.H * ed.k)) centimetres, rim \(Format.fx(ed.design.pts.last!.x * 2 * ed.k)) centimetres across")
  }

  static func fit(_ d: Design, _ r: Results, kT: Double, size: CGSize, editing: Bool = false) -> Fit {
    var R = r.maxR, Ht = r.H
    for p in d.pts + d.anchors(.trim) {
      for h in [p.hin, p.hout] { R = max(R, p.x, p.x + h.dx); Ht = max(Ht, p.y + h.dy) }
    }
    R *= kT; Ht *= kT
    // room for the depth label at the side, and for the tools palette along the top while editing
    let padX = 62.0, padT = editing ? 72.0 : 40.0, padB = 40.0
    let w = Double(size.width), h = Double(size.height)
    let s = max(1, min((w - 2 * padX) / (2 * max(R, 0.1)), (h - padT - padB) / max(Ht, 0.1)))
    return Fit(s: s, cx: w / 2, baseY: padT + Ht * s + (h - padT - padB - Ht * s) / 2)
  }

  // MARK: Drawing

  private var ink: Color { scheme == .dark ? Color(white: 0.93) : Color(red: 0.17, green: 0.14, blue: 0.13) }
  private var muted: Color { .secondary }
  private var grid: Color { scheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.05) }
  private var gridStrong: Color { scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.09) }

  private func draw(_ ctx: inout GraphicsContext, size: CGSize, r: Results, fit: Fit) {
    let kp = ed.k, kg = ed.kGhost, kT = ed.kThrown
    let X = { (x: Double) in CGFloat(fit.cx + x * fit.s) }
    let Y = { (y: Double) in CGFloat(fit.baseY - y * fit.s) }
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

    func mirrored(_ chain: [P], _ k: Double) -> Path {
      var p = Path()
      guard let first = chain.first else { return p }
      p.move(to: CGPoint(x: X(first.x * k), y: Y(first.y * k)))
      for q in chain.dropFirst() { p.addLine(to: CGPoint(x: X(q.x * k), y: Y(q.y * k))) }
      for q in chain.reversed() { p.addLine(to: CGPoint(x: X(-q.x * k), y: Y(q.y * k))) }
      p.closeSubpath()
      return p
    }

    // water to the fill line
    if r.ok && r.cavFill.count > 1 && r.fillLevel > ed.design.floor {
      ctx.fill(mirrored(r.cavFill, kp), with: .color(Color.water.opacity(0.22)))
      let top = (x: r.fillLineR, y: r.fillLevel)
      var line = Path()
      line.move(to: CGPoint(x: X(-top.x * kp), y: Y(top.y * kp))); line.addLine(to: CGPoint(x: X(top.x * kp), y: Y(top.y * kp)))
      ctx.stroke(line, with: .color(.water), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
      ctx.draw(Text("fill line").font(.caption2).foregroundStyle(Color.water),
               at: CGPoint(x: X(-top.x * kp) + 6, y: Y(top.y * kp) + 10), anchor: .leading)
    }

    // clay section
    if r.ok {
      let path = mirrored(r.clayChain, kp)
      ctx.fill(path, with: .color(Color.clayFill.opacity(scheme == .dark ? 0.55 : 1)))
      ctx.stroke(path, with: .color(.clay), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
    } else {
      let path = mirrored(r.outer, kp)
      ctx.fill(path, with: .color(Color.clayFill.opacity(0.6)))
      ctx.stroke(path, with: .color(.red), lineWidth: 1.6)
    }

    // trim outline: the clay as thrown, before trimming, hatched where it's trimmed away
    if !r.trimLoop.isEmpty {
      let tp = Geometry.sampleOuter(ed.design.trimPts, per: 24)
      for sgn in [1.0, -1.0] {
        var region = Path()
        region.move(to: CGPoint(x: X(sgn * r.trimLoop[0].x * kp), y: Y(r.trimLoop[0].y * kp)))
        for q in r.trimLoop.dropFirst() { region.addLine(to: CGPoint(x: X(sgn * q.x * kp), y: Y(q.y * kp))) }
        region.closeSubpath()
        ctx.fill(region, with: .color(Color.clayFill.opacity(0.35)))
        let box = region.boundingRect
        ctx.drawLayer { layer in
          layer.clip(to: region)
          var hatch = Path()
          var x = box.minX - box.height
          while x < box.maxX {
            hatch.move(to: CGPoint(x: x, y: box.maxY)); hatch.addLine(to: CGPoint(x: x + box.height, y: box.minY))
            x += 6
          }
          layer.stroke(hatch, with: .color(Color.clay.opacity(0.8)), lineWidth: 1)
        }
        var outline = Path()
        outline.move(to: CGPoint(x: X(sgn * tp[0].x * kp), y: Y(tp[0].y * kp)))
        for q in tp.dropFirst() { outline.addLine(to: CGPoint(x: X(sgn * q.x * kp), y: Y(q.y * kp))) }
        ctx.stroke(outline, with: .color(.clay), style: StrokeStyle(lineWidth: 1.4, dash: [4, 3]))
      }
    }

    // ghost outline: left wall down, across the base, right wall up
    var ghost = Path()
    let rev = Array(r.outer.reversed())
    if let f = rev.first {
      ghost.move(to: CGPoint(x: X(-f.x * kg), y: Y(f.y * kg)))
      for q in rev.dropFirst() { ghost.addLine(to: CGPoint(x: X(-q.x * kg), y: Y(q.y * kg))) }
      for q in r.outer { ghost.addLine(to: CGPoint(x: X(q.x * kg), y: Y(q.y * kg))) }
    }
    ctx.stroke(ghost, with: .color(.gray), style: StrokeStyle(lineWidth: 1.3, dash: [6, 5]))

    // centre axis
    var axis = Path()
    axis.move(to: CGPoint(x: fit.cx, y: Double(Y(r.H * kT)) - 20)); axis.addLine(to: CGPoint(x: fit.cx, y: fit.baseY + 10))
    ctx.stroke(axis, with: .color(.gray.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [10, 4, 2, 4]))

    // dimensions in the displayed state: outside, then inside in blue
    let pts = ed.design.pts
    let rim = pts[pts.count - 1], base = pts[0]
    let topY = min(Double(Y(r.H * max(kp, kg))), pts.map { Double(Y(($0.y + max(0, $0.hin.dy)) * kp)) }.min() ?? 0)
    // the rim may sit below the shoulder, or close at the axis (then there is nothing to measure)
    if rim.x > 0.02 {
      let rimOnTop = rim.y >= r.H - 1e-6
      let y = rimOnTop ? CGFloat(min(topY, Double(Y(r.H * kp)))) - 14 : Y(rim.y * kp) - 10
      hDim(&ctx, X(-rim.x * kp), X(rim.x * kp), y,
           "Ø \(Format.fx(rim.x * 2 * kp))", r.ok && !r.closed ? "in \(Format.fx(r.inRimR * 2 * kp))" : nil, below: false)
    }
    hDim(&ctx, X(-base.x * kp), X(base.x * kp), CGFloat(fit.baseY) + 16,
         "Ø \(Format.fx(base.x * 2 * kp))", r.ok ? "floor in \(Format.fx(r.inFloorR * 2 * kp))" : nil, below: true)
    if r.maxR - max(rim.x, base.x) > 0.02 {
      hDim(&ctx, X(-r.maxR * kp), X(r.maxR * kp), Y(r.maxY * kp),
           "Ø \(Format.fx(r.maxR * 2 * kp))", r.ok ? "in \(Format.fx(r.inMaxR * 2 * kp))" : nil, below: false)
    }
    vDim(&ctx, X(r.maxR * kT) + 18, CGFloat(fit.baseY), Y(r.H * kp), Format.fx(r.H * kp), color: ink, leading: true)
    if r.ok {
      vDim(&ctx, X(-r.maxR * kT) - 18, Y(ed.design.floor * kp), Y(r.brim * kp), "depth\n\(Format.fx(r.depth * kp))", color: .water, leading: false)
    }

    // handles and anchors, trim outline first so the wall's points sit on top
    guard ed.editing else { return }
    for line in [Design.Line.trim, .wall] {
      let lp = ed.design.anchors(line), lineInk: Color = line == .trim ? .clay : ink
      for (i, p) in lp.enumerated() {
        let sel = line == ed.selLine && i == ed.selected
        for side in [Design.Side.hin, .hout] {
          if (i == 0 && side == .hin) || (i == lp.count - 1 && side == .hout) { continue }
          let hd = side == .hin ? p.hin : p.hout
          if hd.length < 1e-6 { continue }
          let a = CGPoint(x: X(p.x * kp), y: Y(p.y * kp)), hp = CGPoint(x: X((p.x + hd.dx) * kp), y: Y((p.y + hd.dy) * kp))
          var l = Path(); l.move(to: a); l.addLine(to: hp)
          ctx.stroke(l, with: .color(Color.clay.opacity(sel ? 1 : 0.4)), lineWidth: 1)
          let dot = Path(ellipseIn: CGRect(x: hp.x - 5, y: hp.y - 5, width: 10, height: 10))
          ctx.fill(dot, with: .color(Color(.systemBackground)))
          ctx.stroke(dot, with: .color(Color.clay.opacity(sel ? 1 : 0.55)), lineWidth: 1.5)
        }
      }
      for (i, p) in lp.enumerated() {
        let end = i == 0 || i == lp.count - 1, sel = line == ed.selLine && i == ed.selected
        let a = CGPoint(x: X(p.x * kp), y: Y(p.y * kp)), rr: CGFloat = (sel ? 9 : 7.5) * (line == .trim ? 0.85 : 1)
        let shape: Path
        if ed.design.pointMode(i, line: line) == .smooth {
          shape = Path(ellipseIn: CGRect(x: a.x - rr, y: a.y - rr, width: rr * 2, height: rr * 2))
        } else {
          var d = Path()
          d.move(to: CGPoint(x: a.x, y: a.y - rr * 1.1)); d.addLine(to: CGPoint(x: a.x + rr * 1.1, y: a.y))
          d.addLine(to: CGPoint(x: a.x, y: a.y + rr * 1.1)); d.addLine(to: CGPoint(x: a.x - rr * 1.1, y: a.y)); d.closeSubpath()
          shape = d
        }
        ctx.fill(shape, with: .color(end ? Color(.systemBackground) : lineInk))
        ctx.stroke(shape, with: .color(sel ? (line == .trim ? ink : .clay) : lineInk), lineWidth: end || sel ? 2.5 : 1.5)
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

  // MARK: Touch

  private func toModel(_ pt: CGPoint, _ fit: Fit) -> (x: Double, y: Double) {
    let snap = { (v: Double) in (v * 20).rounded() / 20 } // 0.5 mm in the displayed scale
    return (snap((Double(pt.x) - fit.cx) / fit.s) / ed.k, snap((fit.baseY - Double(pt.y)) / fit.s) / ed.k)
  }

  private func hitTest(_ pt: CGPoint, _ fit: Fit) -> Target? {
    let kp = ed.k
    let X = { (x: Double) in fit.cx + x * fit.s }, Y = { (y: Double) in fit.baseY - y * fit.s }
    var best: (Target, Double)?
    func consider(_ t: Target, _ x: Double, _ y: Double, _ radius: Double) {
      let d = hypot(Double(pt.x) - x, Double(pt.y) - y)
      if d <= radius && (best == nil || d < best!.1) { best = (t, d) }
    }
    for line in [Design.Line.wall, .trim] {
      let pts = ed.design.anchors(line)
      for (i, p) in pts.enumerated() {
        for side in [Design.Side.hin, .hout] {
          if (i == 0 && side == .hin) || (i == pts.count - 1 && side == .hout) { continue }
          let hd = side == .hin ? p.hin : p.hout
          if hd.length < 1e-6 { continue }
          consider(.handle(line, i, side), X((p.x + hd.dx) * kp), Y((p.y + hd.dy) * kp), 18)
        }
      }
    }
    // anchors win when they overlap a handle
    if let b = best { best = (b.0, b.1 + 6) }
    for line in [Design.Line.wall, .trim] {
      for (i, p) in ed.design.anchors(line).enumerated() { consider(.anchor(line, i), X(p.x * kp), Y(p.y * kp), 24) }
    }
    return best?.0
  }

  private func drag(_ fit: Fit) -> some Gesture {
    DragGesture(minimumDistance: 0, coordinateSpace: .local)
      .onChanged { v in
        if dragFit == nil {
          dragFit = fit
          target = hitTest(v.startLocation, fit)
          switch target {
          case .anchor(let line, let i), .handle(let line, let i, _): ed.select(line, i)
          case nil: break
          }
          ed.dragging = target != nil
        }
        guard let target, hypot(v.translation.width, v.translation.height) > 2 else { return }
        let m = toModel(v.location, dragFit ?? fit)
        switch target {
        case .anchor(let line, let i): ed.design.movePoint(i, x: m.x, y: m.y, line: line)
        case .handle(let line, let i, let side): ed.design.moveHandle(i, side, x: m.x, y: m.y, line: line)
        }
        ed.design.attachTrim()
      }
      .onEnded { v in
        let usedFit = dragFit ?? fit
        let moved = hypot(v.translation.width, v.translation.height) > 6
        let hit = target
        dragFit = nil
        target = nil
        ed.dragging = false
        if moved { if hit != nil { onCommit() }; return }
        // a tap: double tap toggles smooth/sharp on a point, or adds a point on the wall
        let now = Date()
        let isDouble = lastTap.map { now.timeIntervalSince($0.time) < 0.35 && hypot($0.at.x - v.location.x, $0.at.y - v.location.y) < 30 } ?? false
        if isDouble { lastTap = nil } else { lastTap = (time: now, at: v.location) }
        if isDouble {
          switch hit {
          case .anchor(let line, let i):
            if i > 0 && i < ed.design.anchors(line).count - 1 {
              ed.design.setPointMode(i, ed.design.pointMode(i, line: line) == .smooth ? .sharp : .smooth, line: line)
              onCommit()
            }
          case .handle: break
          case nil:
            let m = toModel(v.location, usedFit), tol = 16 / (usedFit.s * ed.k)
            if let i = ed.design.addTrimPoint(atX: abs(m.x), y: m.y, tolerance: tol) {
              ed.select(.trim, i)
              onCommit()
            } else if let i = ed.design.addPoint(atX: abs(m.x), y: m.y, tolerance: tol) {
              ed.select(.wall, i)
              onCommit()
            }
          }
        } else if hit == nil {
          ed.select(.wall, -1)
        }
      }
  }
}
