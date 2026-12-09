import SwiftUI
import SceneKit
import PotteryKit

/// A look-only 3D view of the design, as on the website: each shown layer turned on the wheel
/// from its cross-section, in its layer colour. Drag to turn it, pinch to zoom. "Cut away"
/// opens a quarter so the walls, floor and any nested layers show.
struct Pot3DView: View {
  let design: Design
  @State private var fired: Bool
  @State private var cut: Bool
  @State private var resetCount = 0
  @Environment(\.dismiss) private var dismiss

  init(design: Design, fired: Bool, cut: Bool = false) {
    self.design = design
    _fired = State(initialValue: fired)
    _cut = State(initialValue: cut)
  }

  var body: some View {
    NavigationStack {
      PotScene(design: design, fired: fired, cut: cut, resetCount: resetCount)
        .background(Color(.systemBackground))
        .overlay(alignment: .bottom) {
          Text("Drag to turn · pinch to zoom")
            .font(.footnote).foregroundStyle(.secondary).padding(.bottom, 8)
        }
        .navigationTitle("3D view")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .topBarLeading) {
            Button("Reset") { resetCount += 1 }
          }
          ToolbarItem(placement: .topBarTrailing) {
            Button("Done") { dismiss() }.fontWeight(.semibold)
          }
          ToolbarItemGroup(placement: .bottomBar) {
            Picker("View", selection: $fired) {
              Text("Fired").tag(true); Text("Thrown").tag(false)
            }
            .pickerStyle(.segmented).frame(width: 170)
            Spacer()
            Toggle("Cut away", isOn: $cut)
              .toggleStyle(.button)
          }
        }
    }
  }
}

/// The SceneKit view. The pot is rebuilt when the design, fired/thrown or the cut changes;
/// the camera goes back to its starting place on Reset.
private struct PotScene: UIViewRepresentable {
  let design: Design
  let fired: Bool
  let cut: Bool
  let resetCount: Int

  final class Coordinator {
    var built: (Design, Bool, Bool)?
    var resetCount = -1
    let pot = SCNNode()
    let camera = SCNNode()
    var radius: Float = 1
  }
  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeUIView(context: Context) -> SCNView {
    let view = SCNView()
    view.backgroundColor = .clear
    view.antialiasingMode = .multisampling4X
    view.autoenablesDefaultLighting = false
    view.allowsCameraControl = true
    view.defaultCameraController.interactionMode = .orbitTurntable
    view.defaultCameraController.inertiaEnabled = true
    let scene = SCNScene()
    view.scene = scene
    scene.rootNode.addChildNode(context.coordinator.pot)

    let cam = SCNCamera()
    cam.projectionDirection = .horizontal // portrait: fit the width
    cam.fieldOfView = 30
    cam.zNear = 0.05; cam.zFar = 1000
    context.coordinator.camera.camera = cam
    scene.rootNode.addChildNode(context.coordinator.camera)
    view.pointOfView = context.coordinator.camera

    func light(_ type: SCNLight.LightType, _ intensity: CGFloat, at p: SCNVector3? = nil) {
      let l = SCNLight(); l.type = type; l.intensity = intensity
      let n = SCNNode(); n.light = l
      if let p { n.position = p; n.look(at: SCNVector3Zero) }
      scene.rootNode.addChildNode(n)
    }
    light(.ambient, 380)
    light(.directional, 950, at: SCNVector3(-6, 7, 5))
    light(.directional, 220, at: SCNVector3(6, 2, 4))
    light(.directional, 260, at: SCNVector3(3, 4, -7))
    return view
  }

  func updateUIView(_ view: SCNView, context: Context) {
    let c = context.coordinator
    if c.built.map({ $0.0 != design || $0.1 != fired || $0.2 != cut }) ?? true {
      build(c)
      c.built = (design, fired, cut)
    }
    if c.resetCount != resetCount {
      c.resetCount = resetCount
      let el = Float(30 * Double.pi / 180), az = Float(-35 * Double.pi / 180)
      let dist = c.radius / sin(Float(15 * Double.pi / 180)) * 1.04
      c.camera.position = SCNVector3(dist * cos(el) * sin(az), dist * sin(el), dist * cos(el) * cos(az))
      c.camera.look(at: SCNVector3Zero)
      view.defaultCameraController.target = SCNVector3Zero
    }
  }

  private func build(_ c: Coordinator) {
    c.pot.childNodes.forEach { $0.removeFromParentNode() }
    var shown = design.layers.indices.filter { !design.layers[$0].hidden }
    if shown.isEmpty { shown = [0] }
    // cut away the quarter facing the camera's start position (from 190° to 280°)
    let deg = Double.pi / 180
    let a0 = cut ? 280 * deg : 0, a1 = cut ? 550 * deg : 2 * Double.pi
    var R = 0.1, H = -Double.infinity, lo = Double.infinity
    for i in shown {
      let l = design.layers[i]
      let k = fired ? 1 : Geometry.shrinkFactor(l)
      let r = Geometry.compute(l)
      // an upside-down layer turns over within its own height; a lifted one stands higher
      let turn = { (lp: [P]) in (l.upsideDown ? Lathe.flipped(lp, height: r.H) : lp).map { P(x: $0.x * k, y: ($0.y + l.lift) * k) } }
      let loop = turn(Lathe.sectionLoop(r))
      guard loop.count > 2 else { continue }
      for p in loop { R = max(R, p.x); H = max(H, p.y); lo = min(lo, p.y) }
      let color = UIColor(LayerColors.color(i))
      let layerNode = SCNNode()
      // later layers sit a hair higher, so pots on the same base don't flicker
      layerNode.position.y = Float(i) * 0.002
      // the cut faces show the section, lighter than the outside
      // (the first layer's matches the section fill of the drawing)
      addSolid(loop, to: layerNode, a0, a1, color: color, capColor: i == 0 ? UIColor(Color.clayFill) : color.mixed(with: .white, 0.5))
      // thrown: the clay that will be trimmed away, around the foot, in a sandier tint
      if !fired {
        let trim = turn(Lathe.trimSectionLoop(r))
        if trim.count > 2 {
          for p in trim { R = max(R, p.x) }
          let tint = color.mixed(with: Self.trimSand, 0.5)
          addSolid(trim, to: layerNode, a0, a1, color: tint, capColor: tint.mixed(with: .white, 0.4))
        }
      }
      c.pot.addChildNode(layerNode)
    }
    // centre on the shown layers, from the lowest base to the highest top
    if !lo.isFinite || !H.isFinite { lo = 0; H = 0.1 }
    c.pot.position = SCNVector3(0, Float(-(H + lo) / 2), 0)
    c.radius = Float(hypot(R, (H - lo) / 2))
  }

  /// Website's TRIM_SAND (web/src/view3d.js): the trim allowance is its layer colour mixed halfway to this.
  static let trimSand = UIColor(red: 0xe3 / 255.0, green: 0xc4 / 255.0, blue: 0x9b / 255.0, alpha: 1)

  private func addSolid(_ loop: [P], to node: SCNNode, _ a0: Double, _ a1: Double, color: UIColor, capColor: UIColor) {
    node.addChildNode(SCNNode(geometry: latheGeometry(loop, a0, a1, steps: cut ? 72 : 96, color: color)))
    guard cut else { return }
    let path = UIBezierPath()
    path.move(to: CGPoint(x: loop[0].x, y: loop[0].y))
    for p in loop.dropFirst() { path.addLine(to: CGPoint(x: p.x, y: p.y)) }
    path.close()
    for a in [a0, a1] {
      let shape = SCNShape(path: path, extrusionDepth: 0)
      shape.materials = [material(capColor)]
      let n = SCNNode(geometry: shape)
      n.eulerAngles.y = Float(a)
      node.addChildNode(n)
    }
  }

  private func latheGeometry(_ loop: [P], _ a0: Double, _ a1: Double, steps: Int, color: UIColor) -> SCNGeometry {
    let m = Lathe.mesh(loop, from: a0, to: a1, steps: steps)
    var verts: [SCNVector3] = [], norms: [SCNVector3] = []
    verts.reserveCapacity(m.vertexCount); norms.reserveCapacity(m.vertexCount)
    for v in 0..<m.vertexCount {
      verts.append(SCNVector3(m.positions[3 * v], m.positions[3 * v + 1], m.positions[3 * v + 2]))
      norms.append(SCNVector3(m.normals[3 * v], m.normals[3 * v + 1], m.normals[3 * v + 2]))
    }
    let element = SCNGeometryElement(indices: (0..<Int32(m.vertexCount)).map { $0 }, primitiveType: .triangles)
    let g = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: norms)], elements: [element])
    g.materials = [material(color)]
    return g
  }

  private func material(_ color: UIColor) -> SCNMaterial {
    let m = SCNMaterial()
    m.lightingModel = .lambert
    m.diffuse.contents = color
    m.isDoubleSided = true
    return m
  }
}

private extension UIColor {
  func mixed(with other: UIColor, _ t: CGFloat) -> UIColor {
    var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
    var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
    getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
    other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
    return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, alpha: 1)
  }
}
