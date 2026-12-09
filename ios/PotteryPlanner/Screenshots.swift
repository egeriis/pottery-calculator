import Foundation
import PotteryKit

/// CI screenshots: `SIMCTL_CHILD_SCREENSHOT_SCENE=<scene> xcrun simctl launch …` starts the app
/// in a fresh, signed-out library with demo pots, showing one scene. Never set in normal use.
enum Screenshots {
  static let scene: String? = ProcessInfo.processInfo.environment["SCREENSHOT_SCENE"]

  static func libraryURL() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("screenshot-\(UUID().uuidString).json")
  }

  @MainActor static func seed(_ library: Library) {
    func layer(_ p: [(Double, Double)]) -> PotLayer {
      var l = PotLayer.default
      l.pts = Geometry.withAutoHandles(p)
      return l
    }
    func pot(_ name: String, _ p: [(Double, Double)]) -> Design { Design(name: name, layers: [layer(p)]) }
    let closed = pot("Closed form", [(3, 0), (6, 5), (5, 11), (0, 12)])
    let curl = pot("Rim below the shoulder", [(3.5, 0), (6, 6), (4.5, 10.5), (3, 8.5)])
    let bowl = pot("Bowl", [(3, 0), (7, 2.5), (9.5, 6), (10, 7.5)])
    var bigBowl = pot("Big bowl", [(3.5, 0), (8, 2.8), (11, 7), (11.8, 9)])
    bigBowl.layers[0].wall = 0.6; bigBowl.layers[0].floor = 0.8; bigBowl.layers[0].trim = 60
    bigBowl.layers[0].addTrimOutline()
    // three bowls that nest, each with its own sizes and clay
    var medium = layer([(2.4, 0), (5.4, 2), (7.2, 4.6), (7.6, 5.8)])
    medium.name = "Medium"; medium.wall = 0.5; medium.trim = 60
    var small = layer([(1.8, 0), (3.8, 1.4), (5, 3.2), (5.3, 4)])
    small.name = "Small"; small.wall = 0.45; small.trim = 60
    var large = layer([(3, 0), (7, 2.5), (9.5, 6), (10, 7.5)])
    large.name = "Large"; large.trim = 60
    let nesting = Design(name: "Nesting bowls", layers: [large, medium, small])
    // a jar with a lid thrown upside down
    var body = layer([(4, 0), (5.6, 5), (5.2, 11), (4.2, 13)])
    body.name = "Body"
    var lid = layer([(1.6, 0), (3.6, 1.6), (4.6, 3.6), (4.8, 4.6)])
    lid.name = "Lid"; lid.wall = 0.5; lid.floor = 0.6; lid.upsideDown = true
    if scene == "lift" { lid.lift = 13 }
    // a jar with a gallery for its lid: the rim folds in, so the wall bands overlap
    func sharp(_ p: [(Double, Double)]) -> [PotteryKit.Anchor] { p.map { PotteryKit.Anchor(x: $0.0, y: $0.1, type: .sharp, hin: .zero, hout: .zero) } }
    var gLid = PotLayer.default
    gLid.name = "Lid"; gLid.upsideDown = true; gLid.lift = 1.7; gLid.wall = 0.55; gLid.floor = 0.65
    gLid.pts = sharp([(5.05, 0), (5.05, 0.65), (4.15, 0.65), (4.1, 6.3)])
    var gJar = PotLayer.default
    gJar.name = "Jar"; gJar.wall = 0.55; gJar.floor = 0.7
    gJar.pts = sharp([(4.3, 0), (5.7, 0), (5.7, 0.65), (5.7, 8.3), (5.16, 8.3), (5.16, 7.25), (4.15, 7.25)])
    let gallery = Design(name: "Lidded jar", layers: [gLid, gJar])
    // the lid drawn first, the body lowered under it
    if scene == "lowered" { body.lift = -13 }
    let jar = Design(name: "Jar with lid", layers: scene == "lowered" ? [lid, body] : [body, lid])
    // the last one created is shown by the editor scenes
    let first: Design = switch scene {
    case "closed": closed
    case "trim", "trim-fired", "3d-trim": bigBowl
    case "layers", "3d-layers": nesting
    case "upside-down", "3d-upside-down", "lift", "lowered", "3d-lowered": jar
    case "gallery", "3d-gallery": gallery
    default: curl
    }
    for d in [bowl, first == closed ? curl : closed, first] { _ = library.create(d) }
  }

  /// The design an editor scene opens, or nil for library scenes.
  static var opensEditor: Bool { scene == "closed" || scene == "curl" || scene == "tools" || scene == "trim" || scene == "trim-fired" || scene == "3d-trim" || scene == "sizes" || scene == "layers" || scene == "3d" || scene == "3d-layers" || scene == "zoom" || scene == "upside-down" || scene == "3d-upside-down" || scene == "lift" || scene == "lowered" || scene == "3d-lowered" || scene == "gallery" || scene == "3d-gallery" }
  static var deleteDialog: Bool { scene == "delete" }
}
